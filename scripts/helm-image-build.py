"""PREPARATION prototype: owned AMD64 main-source OCI build; no Kubernetes claim."""
import argparse,base64,hashlib,json,os,re,shutil,signal,ssl,stat,subprocess,sys,tarfile,tempfile,threading,time,uuid
from pathlib import Path,PurePosixPath
INDEX='application/vnd.oci.image.index.v1+json';MANIFEST='application/vnd.oci.image.manifest.v1+json'
CONFIG='application/vnd.oci.image.config.v1+json';INTOTO='application/vnd.in-toto+json'
BUILDKIT='moby/buildkit@sha256:cec9f139f45e93c5c69c60f8b07cfad9f43f4ef6b6a6cd917527fea5ff2e3dea';OWNER_LABEL='io.swiftregistry.helm450-builder';JSON_LIMIT=8*1024*1024
class Rejected(RuntimeError):pass
def need(condition,message):
    if not condition:raise Rejected(message)
def sha(data):return hashlib.sha256(data).hexdigest()
def safe_name(name):
    p=PurePosixPath(name);need(not p.is_absolute() and '..' not in p.parts,'unsafe archive path');return str(p)
def unique_builder_record(output,name):
    records={}
    for line in output.splitlines():
        value=json.loads(line);need(isinstance(value,dict),'invalid Buildx listing')
        if value.get('Name')==name:records[json.dumps(value,sort_keys=True)]=value
    need(len(records)==1,'unexpected Buildx node identity')
    value=next(iter(records.values()));nodes=value.get('Nodes')
    need(value.get('Driver')=='docker-container' and isinstance(nodes,list) and len(nodes)==1 and
         isinstance(nodes[0],dict) and nodes[0].get('Name')==name+'0','unexpected Buildx node identity')
    return value
def inspect_oci(path,deadline,expected_source,expected_owner):
    """Validate all tar blobs, descriptors and attestations without extracting layers.""";members={};sizes={};seen={};runtime=[];attestations=[];visiting=set();visited=set()
    need(path.is_file() and 0<path.stat().st_size<=8*1024**3,'OCI archive size is invalid')
    with tarfile.open(path,'r:*') as archive:
        for member in archive:
            need(time.monotonic()<deadline,'OCI verification deadline');name=safe_name(member.name);need(name not in seen,'duplicate archive member');seen[name]=True
            need(len(seen)<=20000,'too many archive entries')
            if member.isdir():continue
            need(member.isfile() and not member.issym() and not member.islnk(),'non-regular OCI entry')
            need(name in {'index.json','oci-layout'} or re.fullmatch(r'blobs/sha256/[0-9a-f]{64}',name),'unexpected OCI entry')
            source=archive.extractfile(member);need(source is not None,'missing archive bytes')
            digest=hashlib.sha256();count=0
            while chunk:=source.read(1024*1024):need(time.monotonic()<deadline,'OCI verification deadline');digest.update(chunk);count+=len(chunk)
            need(count==member.size,'truncated blob')
            if name.startswith('blobs/'):
                need(digest.hexdigest()==name.rsplit('/',1)[1],'blob hash mismatch');sizes['sha256:'+digest.hexdigest()]=count
            members[name]=member
        def document(name):
            need(name in members and members[name].size<=JSON_LIMIT,'missing or oversized OCI JSON');return json.load(archive.extractfile(members[name]))
        need(document('oci-layout')=={'imageLayoutVersion':'1.0.0'},'unsupported OCI layout')
        root=document('index.json');need(root.get('schemaVersion')==2 and root.get('manifests'),'empty OCI index')
        def blob(desc):
            digest=desc.get('digest','');need(re.fullmatch(r'sha256:[0-9a-f]{64}',digest) and digest in sizes,'missing descriptor blob')
            need(type(desc.get('size')) is int and desc['size']==sizes[digest],'descriptor size mismatch');return 'blobs/sha256/'+digest.split(':')[1]
        def visit(desc):
            name=blob(desc);digest=desc['digest']
            need(digest not in visiting,'descriptor cycle')
            if digest in visited:return
            visiting.add(digest);kind=desc.get('mediaType');value=document(name)
            need(value.get('schemaVersion')==2 and value.get('mediaType',kind)==kind,'manifest schema mismatch')
            if kind==INDEX:
                need(value.get('manifests'),'empty nested index')
                for child in value['manifests']:visit(child)
            elif kind==MANIFEST:
                config_desc=value.get('config',{});config_name=blob(config_desc);config=document(config_name)
                layers=value.get('layers',[]);need(layers,'zero-data manifest')
                for layer in layers:blob(layer)
                artifact=value.get('artifactType') or desc.get('annotations',{}).get('vnd.docker.reference.type')=='attestation-manifest'
                if not artifact and config.get('os')=='linux' and config.get('architecture')=='amd64':
                    need(config_desc.get('mediaType')==CONFIG and sum(layer['size'] for layer in layers)>0,'invalid runtime content')
                    need(all(layer.get('mediaType') in {'application/vnd.oci.image.layer.v1.tar','application/vnd.oci.image.layer.v1.tar+gzip','application/vnd.oci.image.layer.v1.tar+zstd'} and layer['size']>0 for layer in layers),'invalid runtime layers')
                    fs=config.get('rootfs',{});need(fs.get('type')=='layers' and len(fs.get('diff_ids',[]))==len(layers) and all(re.fullmatch(r'sha256:[0-9a-f]{64}',item) for item in fs['diff_ids']),'invalid rootfs config')
                    platform=desc.get('platform',{})
                    need(not platform or (platform.get('os'),platform.get('architecture'))==('linux','amd64'),'descriptor/config platform mismatch')
                    cfg=config.get('config',{});need(cfg.get('Entrypoint')==['/app/swiftregistry'] and cfg.get('Cmd')==['serve'],'wrong actual app entrypoint')
                    need(cfg.get('User')=='app','test image must restore production app user')
                    need(isinstance(cfg.get('Labels'),dict) and cfg['Labels'].get('org.opencontainers.image.revision')==expected_source and cfg['Labels'].get(OWNER_LABEL)==expected_owner,'runtime source/owner binding mismatch');runtime.append((digest,config_desc['digest']))
                else:
                    need(artifact and all(layer.get('mediaType')==INTOTO for layer in layers),'wrong platform or unknown artifact')
                    subject=value.get('subject')
                    if subject:blob(subject)
                    target=subject.get('digest') if subject else desc.get('annotations',{}).get('vnd.docker.reference.digest')
                    need(re.fullmatch(r'sha256:[0-9a-f]{64}',target or ''),'unbound attestation')
                    for layer in layers:
                        statement=document(blob(layer))
                        need(str(statement.get('_type','')).startswith('https://in-toto.io/Statement/'),'invalid attestation statement')
                        need(any(item.get('digest',{}).get('sha256')==target.split(':')[1] for item in statement.get('subject',[])),'attestation subject mismatch')
                        attestations.append((target,statement.get('predicateType','')))
            else:raise Rejected('unsupported OCI descriptor type')
            visiting.remove(digest);visited.add(digest)
        for descriptor in root['manifests']:visit(descriptor)
        need(len(runtime)==1,'expected exactly one linux/amd64 runtime');image_digest,config_digest=runtime[0]
        need(all(target==image_digest for target,_ in attestations),'artifact refers to another image')
        need(any(str(predicate).startswith('https://slsa.dev/provenance/') for _,predicate in attestations),'provenance is missing')
        root_descriptors=[item['digest'] for item in root['manifests']];need(len(root_descriptors)==1,'ambiguous exported root')
        return {'archive_sha256':file_sha(path,deadline),'layout_index_sha256':sha(archive.extractfile(members['index.json']).read()),
                'root_descriptor_digest':root_descriptors[0],'runtime_manifest_digest':image_digest,
                'config_digest':config_digest,'platform':'linux/amd64','provenance_statements':len(attestations),
                'blob_count':len(sizes),'verified_blob_bytes':sum(sizes.values()),
                'import_todo':'kind/containerd CRI exact repository@manifestDigest + platform lookup and real API/Worker exec remain unverified'}
def file_sha(path,deadline):
    h=hashlib.sha256()
    with path.open('rb') as f:
        while chunk:=f.read(1024*1024):need(time.monotonic()<deadline,'file hashing deadline');h.update(chunk)
    return h.hexdigest()
def public_ca(path):
    need(not path.is_symlink() and path.is_file() and 0<path.stat().st_size<=65536,'invalid public CA file');data=path.read_bytes()
    need(b'PRIVATE KEY' not in data and data.count(b'-----BEGIN CERTIFICATE-----')==1 and data.count(b'-----END CERTIFICATE-----')==1,'only one public CA certificate is accepted')
    ssl.PEM_cert_to_DER_cert(data.decode('ascii'));result=subprocess.run(['openssl','x509','-in',str(path),'-noout','-ext','basicConstraints'],capture_output=True,timeout=10)
    need(result.returncode==0 and re.search(rb'(?m)^\s*CA:TRUE(?:,\s*pathlen:\d+)?\s*$',result.stdout),'input is not a CA certificate')
    result=subprocess.run(['openssl','verify','-CAfile',str(path),str(path)],capture_output=True,timeout=10);need(result.returncode==0,'public CA validity/self-trust failed');return data
def private_parent(path):
    path=path.absolute()
    for item in [path,*path.parents]:
        info=item.lstat();need(not stat.S_ISLNK(info.st_mode),'symlink output ancestor')
        need(info.st_uid in {0,os.getuid()},'foreign output ancestor');need(not info.st_mode&0o022 or (info.st_uid==0 and info.st_mode&stat.S_ISVTX),'writable output ancestor')
    need(path.is_dir() and not path.stat().st_mode&0o077,'output parent must be private');return path
def extract_git_archive(repository,revision,destination,deadline):
    """Git archive, never the mutable worktree; reject unsafe entries rather than resolving links.""";archive=destination.parent/'source.tar'
    with archive.open('xb') as output:
        subprocess.run(['git','-C',str(repository),'archive','--format=tar',revision],stdout=output,check=True,timeout=min(60,deadline-time.monotonic()))
    need(archive.stat().st_size<=512*1024**2,'source archive oversized')
    with tarfile.open(archive) as source:
        for member in source:
            name=safe_name(member.name);target=destination/name
            need(member.isdir() or member.isfile(),'source archive contains a link/special file');need(not target.exists(),'duplicate source path')
            if member.isdir():target.mkdir(parents=True,exist_ok=False)
            else:
                target.parent.mkdir(parents=True,exist_ok=True)
                with target.open('xb') as output:shutil.copyfileobj(source.extractfile(member),output)
                target.chmod(member.mode&0o777)
    archive.unlink()
    required=['infra/docker/server.Dockerfile','server/Package.swift','server/Package.resolved','server/Sources','server/Tests','scripts/ci-verify-swift-lock.swift']
    lines=subprocess.check_output(['git','-C',str(repository),'ls-tree','-r',revision,'--',*required],text=True,timeout=20).splitlines();need(lines,'no build inputs');count=0
    for line in lines:
        meta,name=line.split('\t',1);mode,kind,digest=meta.split()
        need(kind=='blob' and mode in {'100644','100755'},'unsupported build-input type')
        target=destination/name;need(target.is_file() and not target.is_symlink(),'Git archive omitted a build input')
        content=target.read_bytes();need(hashlib.sha1(b'blob '+str(len(content)).encode()+b'\0'+content).hexdigest()==digest,'Git build input changed')
        count+=1
    return count
def live_group_members(group,deadline):
    """Read group identity/state without ps on Linux slim; zombies cannot execute work."""
    need(time.monotonic()<deadline,'process group inventory deadline');members={}
    if sys.platform=='linux':
        for entry in Path('/proc').iterdir():
            if not entry.name.isdigit():continue
            need(time.monotonic()<deadline,'process group inventory deadline')
            try:fields=(entry/'stat').read_text().rsplit(')',1)[1].split()
            except (FileNotFoundError,ProcessLookupError):continue
            if int(fields[2])==group and fields[0] not in ('Z','X'):
                members[int(entry.name)]=fields[19] # starttime prevents accepting a replaced PID
    else:
        need(sys.platform=='darwin','unsupported process group inventory')
        try:result=subprocess.run(['/bin/ps','-g',str(group),'-o','pid=,pgid=,stat=,lstart='],capture_output=True,text=True,
                                  timeout=deadline-time.monotonic())
        except subprocess.TimeoutExpired:raise Rejected('process group inventory deadline') from None
        need(result.returncode in (0,1) and not result.stderr and len(result.stdout)<=1024*1024 and
             (result.returncode==0 or not result.stdout.strip()),'process group inventory unavailable')
        for line in result.stdout.splitlines():
            fields=line.split()
            need(len(fields)>=8,'invalid process group inventory')
            if int(fields[1])==group and not fields[2].startswith(('Z','X')):
                members[int(fields[0])]=' '.join(fields[3:])
    return members

def owned_process(command,**kwargs):
    need(sys.implementation.name=='cpython' and all(hasattr(os,name) for name in
         ('waitid','P_PID','WEXITED','WNOHANG','WNOWAIT','CLD_EXITED')) and callable(os.waitid) and
         all(callable(getattr(subprocess.Popen,name,None)) for name in ('wait','_wait','communicate')),'unreaped child supervision unavailable')
    need('start_new_session' not in kwargs,'session ownership is set by the factory')
    process=None
    try:
        process=subprocess.Popen(command,start_new_session=True,**kwargs)
        process._helm_owned_session=process.pid # Only this factory establishes spawn provenance.
        return process
    except BaseException:
        if process is not None:
            process._helm_owned_session=process.pid
            stop_group(process)
        raise

def wait_without_reaping(process,deadline,timeout=None):
    """Observe this child only; leave its kernel PID pinned until group signals finish."""
    until=min(deadline,time.monotonic()+timeout) if timeout is not None else deadline
    while True:
        need(process.returncode is None,'child was already reaped')
        try:event=os.waitid(os.P_PID,process.pid,os.WEXITED|os.WNOHANG|os.WNOWAIT)
        except ChildProcessError:raise Rejected('child is no longer waitable') from None
        if event is not None:
            need(event.si_pid==process.pid,'unexpected child wait result')
            code=event.si_status if event.si_code==os.CLD_EXITED else -event.si_status
            process._helm_observed_returncode=code;return code
        if time.monotonic()>=until:raise subprocess.TimeoutExpired(process.args,timeout)
        time.sleep(min(.01,max(0,until-time.monotonic())))

def pinned_child(process):
    need(process.returncode is None and getattr(process,'_helm_owned_session',None)==process.pid,
         'refusing reaped or unowned process group')
    try:event=os.waitid(os.P_PID,process.pid,os.WEXITED|os.WNOHANG|os.WNOWAIT)
    except ChildProcessError:raise Rejected('original child ownership is unavailable') from None
    need(event is None or event.si_pid==process.pid,'unexpected child wait result')
    try:need(os.getpgid(process.pid)==process.pid and os.getsid(process.pid)==process.pid,
             'child is not the original session leader')
    except ProcessLookupError:
        # Darwin hides zombie pgid/sid even while WNOWAIT still pins the factory-created child.
        need(sys.platform=='darwin' and event is not None,'original session ownership is unavailable')
        try:again=os.waitid(os.P_PID,process.pid,os.WEXITED|os.WNOHANG|os.WNOWAIT)
        except ChildProcessError:raise Rejected('original child was reaped') from None
        need(again is not None and again.si_pid==process.pid,'zombie child ownership changed')
    return event

def stop_group(process):
    """Own unreaped leader through TERM2s/KILL; reap once, then verify group within KILL5s."""
    if getattr(process,'_helm_group_stopped',False):return
    need(not getattr(process,'_helm_group_signalled',False),'refusing to signal a previously stopped group again')
    event=pinned_child(process) # No fresh PGID inventory can establish ownership after reaping.
    previous={sig:signal.getsignal(sig) for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGHUP)}
    for sig in previous:signal.signal(sig,signal.SIG_IGN)
    try:
        process._helm_group_signalled=True
        until=time.monotonic()+2;live=True
        try:
            if event is not None:live=bool(live_group_members(process.pid,until))
            if live:os.killpg(process.pid,signal.SIGTERM)
            while live and time.monotonic()<until:
                live=bool(live_group_members(process.pid,until))
                if not live:break
                time.sleep(min(.05,max(0,until-time.monotonic())))
        except (Rejected,OSError,subprocess.TimeoutExpired):pass
        finally:
            until=time.monotonic()+5
            # wait/communicate must remain untouched until this final signal is issued.
            pinned_child(process)
            if live:
                try:os.killpg(process.pid,signal.SIGKILL)
                except (PermissionError,ProcessLookupError):
                    # A disappearing group may report EPERM/ESRCH; never accept live members.
                    need(not live_group_members(process.pid,until),'unable to signal live owned group')
            process.communicate(timeout=max(.001,until-time.monotonic()))
            while live_group_members(process.pid,until):
                need(time.monotonic()<until,'owned process group remains alive')
                time.sleep(min(.01,max(0,until-time.monotonic())))
            process._helm_group_stopped=True
    finally:
        for sig,handler in previous.items():signal.signal(sig,handler)
def durable_receipt(root,proof):
    temporary=root/('ledger.tmp-'+uuid.uuid4().hex)
    with os.fdopen(os.open(temporary,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),'w',encoding='utf-8') as output:
        json.dump(proof,output,indent=2);output.write('\n');output.flush();os.fsync(output.fileno())
    temporary.chmod(0o600);os.replace(temporary,root/'ledger.json')
    descriptor=os.open(root,os.O_RDONLY|os.O_DIRECTORY)
    try:os.fsync(descriptor)
    finally:os.close(descriptor)

def recover_builder(proof,docker,flush):
    """One recovery path for normal cleanup and the always-step; no creation/retry."""
    run=proof['run'];need(re.fullmatch('[0-9a-f]{32}',run),'invalid recovery run')
    name='buildx_buildkit_helm450-'+run+'0';volume=name+'_state'
    need(proof['builder']=='helm450-'+run and proof['builder_container_name']==name and proof['state_volume']==volume,'recovery names mismatch')
    states=proof.get('creation');need(isinstance(states,dict) and all(key in states for key in ('volume','builder','container')),'missing durable creation states')
    def same():need(docker('info','--format','{{.ID}}').stdout.strip()==proof['engine_id'],'recovery engine mismatch')
    def inspect(kind,reference):
        result=docker(kind,'inspect',reference,check=False,timeout=10)
        if result.returncode==0:return json.loads(result.stdout)[0]
        need(re.search(r'No such (?:container|volume|object)',result.stderr or '',re.I),'recovery inventory unverified')
        return None
    need(all(type(states[k].get('attempted')) is bool and type(states[k].get('confirmed')) is bool and (not states[k]['confirmed'] or states[k]['attempted']) for k in states),'invalid creation flags')
    same();uncertain=any(states[key]['attempted'] and not states[key]['confirmed'] for key in ('builder','container'))
    until=time.monotonic()+30
    while True:
        same();cid=proof.get('builder_container_id')
        original=inspect('container',cid) if cid else None
        named=inspect('container',name)
        if original is not None:need(named is not None and named['Id']==original['Id'],'builder name replaced')
        data=original or named
        if data is not None:
            need(states['container']['attempted'] or states['builder']['attempted'],'unrequested recovery container')
            state=inspect('volume',volume);need(state is not None and state.get('Labels',{}).get(OWNER_LABEL)==run,'recovery state ownership mismatch')
            need(data['Name']=='/'+name and data['Id'] not in proof.get('preserved_existing_container_ids',[]) and (not cid or data['Id']==cid),'foreign/replaced recovery container')
            need(data['Config'].get('Labels',{}).get(OWNER_LABEL)==run and data['Config']['Image']==BUILDKIT and data['Image']==proof['buildkit_image_id'],'recovery image/label mismatch')
            need(all(m['Type']=='volume' and m['Name']==volume and m['Destination']=='/var/lib/buildkit' for m in data['Mounts']) and len(data['Mounts'])==1,'recovery mount mismatch')
            proof['builder_container_id']=data['Id'];states['container']['confirmed']=True;states['builder']['confirmed']=True;flush()
            same();docker('rm','-f','-v',data['Id'],timeout=10)
            need(inspect('container',data['Id']) is None and inspect('container',name) is None,'builder remains')
            break
        if not uncertain:
            need(not states['container']['confirmed'] or bool(cid),'confirmed builder lacks original CID')
            break
        if time.monotonic()>=until:
            proof['cleanup_indeterminate']=True;flush()
            raise Rejected('builder creation indeterminate; preserve state and ledger')
        time.sleep(1)
    # Never remove state before pending container creation has been observed or ruled out by confirmation.
    until=time.monotonic()+30
    while states['volume']['attempted']:
        same();data=inspect('volume',volume)
        if data is not None:
            need(data['Name']==volume and data.get('Labels',{}).get(OWNER_LABEL)==run,'foreign recovery state')
            states['volume']['confirmed']=True;flush()
            need(not docker('ps','-aq','--filter','volume='+volume).stdout.strip(),'state volume in use')
            same();docker('volume','rm',volume,timeout=10)
            need(inspect('volume',volume) is None,'state volume remains');break
        if states['volume']['confirmed']:break
        if time.monotonic()>=until:
            proof['cleanup_indeterminate']=True;flush();raise Rejected('state creation indeterminate; preserve ledger')
        time.sleep(1)
    proof['cleanup_indeterminate']=False;proof['cleanup_complete']=True;proof['cleanup_errors']=[];flush()

class Stage:
    def __init__(self,args):
        self.args=args;self.run=uuid.uuid4().hex;self.builder='helm450-'+self.run
        self.container_name='buildx_buildkit_'+self.builder+'0';self.volume=self.container_name+'_state'
        self.endpoint=None;self.engine=None;self.root=None;self.work=None;self.config=None;self.cid=None;self.cpu_quota=None
        self.volume_attempted=False;self.volume_created=False;self.container_attempted=False;self.builder_attempted=False;self.before=set();self.deadline=time.monotonic()+7200
        self.env={k:os.environ[k] for k in ('PATH','HOME','LANG','LC_ALL','DOCKER_CONFIG') if k in os.environ}
        self.proof={'run':self.run,'purpose':'test-only main API+Worker OCI builder FIRST STAGE; no Kube/release/production acceptance',
                    'source_sha':args.source_sha,'builder':self.builder,'builder_container_name':self.container_name,'state_volume':self.volume,
                    'outputs_owner':'NEXTSTAGE must verify receipts/import and finally delete this output directory',
                    'build_deadline_seconds':7200,'cleanup_deadline_seconds':180,'build_attempts':1,'passed':False,'cleanup_complete':False,'creation':{kind:{'attempted':False,'confirmed':False} for kind in ('volume','builder','container')}}
    def receipt(self):
        if self.root:durable_receipt(self.root,self.proof)
    def docker(self,*args,timeout=30,check=True,stream=False):
        remaining=min(timeout,self.deadline-time.monotonic());need(remaining>0,'stage deadline')
        command=['docker',*(['--host',self.endpoint] if self.endpoint else []),*(['--config',str(self.config)] if self.config else []),*args]
        process=None;stopping=False
        try:
            need(threading.current_thread() is threading.main_thread(),'spawn handoff requires main thread')
            previous={sig:signal.getsignal(sig) for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGHUP)}
            pending=[]
            def postpone(number,frame):pending.append((number,frame))
            try:
                for sig in previous:signal.signal(sig,postpone)
                process=owned_process(command,env=self.env,text=True,
                                      stdout=None if stream else subprocess.PIPE,stderr=None if stream else subprocess.PIPE)
            finally:
                for sig,handler in previous.items():signal.signal(sig,handler)
                # Replay after STORE_FAST, or after the factory reclaimed an internal failure.
                for number,frame in pending:
                    handler=previous[number]
                    if handler==signal.SIG_IGN:continue
                    if handler==signal.SIG_DFL:raise SystemExit(128+number)
                    handler(number,frame)
            original_wait,original_private_wait=process.wait,process._wait
            deadline=time.monotonic()+remaining
            observer=lambda timeout=None:wait_without_reaping(process,deadline,timeout)
            process.wait=observer;process._wait=observer # communicate's KeyboardInterrupt path uses _wait directly.
            try:output,error=process.communicate(timeout=max(.001,deadline-time.monotonic()))
            finally:process.wait,process._wait=original_wait,original_private_wait
            code=process._helm_observed_returncode
            stopping=True
            stop_group(process) # Normal completion may leave a plugin; signal before real wait reaps its leader.
            need(process.returncode==code,'observed and reaped child status differ')
            result=subprocess.CompletedProcess(command,code,output,error)
            if check:need(result.returncode==0,'Docker '+args[0]+' failed')
            return result
        except BaseException:
            if process is not None and not stopping:stop_group(process)
            raise
    def engine_same(self):need(self.docker('info','--format','{{.ID}}').stdout.strip()==self.engine,'Docker engine changed')
    def owned_container(self):
        data=json.loads(self.docker('inspect',self.container_name).stdout)[0]
        need(data['Id'] not in self.before and (self.cid is None or data['Id']==self.cid),'pre-existing/replaced builder')
        need(data['Name'].lstrip('/')==self.container_name and data['Config']['Image']==BUILDKIT and data['Image']==self.proof['buildkit_image_id'],'builder identity mismatch')
        need(data['Config'].get('Labels',{}).get(OWNER_LABEL)==self.run,'builder label mismatch')
        need([(m['Name'],m['Destination']) for m in data['Mounts'] if m['Type']=='volume']==[(self.volume,'/var/lib/buildkit')],'unexpected builder volume')
        need(all(m['Type']=='volume' for m in data['Mounts']),'unexpected builder bind mount')
        h=data['HostConfig'];need(h['Memory']==6*1024**3 and h['CpuQuota']==self.cpu_quota and h['CpuPeriod']==100000,'builder resource bounds changed')
        self.cid=data['Id'];self.proof['builder_container_id']=self.cid;self.receipt()
        return data
    def execute(self):
        a=self.args;need(re.fullmatch('[0-9a-f]{40}',a.source_sha),'exact Git SHA required')
        current=subprocess.check_output(['git','-C',str(a.repository),'rev-parse','refs/remotes/origin/main'],text=True,timeout=10).strip()
        need(current==a.source_sha,'source must equal caller-verified current origin/main');ca=public_ca(a.public_ca);parent=private_parent(a.output_parent)
        context=os.environ.get('DOCKER_CONTEXT');host=os.environ.get('DOCKER_HOST')
        self.endpoint=self.docker('context','inspect','--format','{{.Endpoints.docker.Host}}',context).stdout.strip() if context else host or self.docker('context','inspect','--format','{{.Endpoints.docker.Host}}').stdout.strip()
        need(self.endpoint.startswith('unix:///'),'local Unix Docker endpoint required')
        self.engine=self.docker('info','--format','{{.ID}}').stdout.strip();need(self.engine,'missing engine ID');self.proof['engine_id']=self.engine
        need(self.docker('info','--format','{{.OSType}}/{{.Architecture}}').stdout.strip() in {'linux/x86_64','linux/amd64'},'native Linux AMD64 required')
        self.before=set(self.docker('ps','-a','--no-trunc','-q').stdout.split());self.proof['preserved_existing_container_ids']=sorted(self.before)
        cpus=os.cpu_count();load=os.getloadavg()[0]
        need(type(cpus) is int and cpus>=4 and 0<=load<=cpus*.75,'CPU/load capacity insufficient')
        self.cpu_quota=min(400000,cpus*75000);self.proof.update(host_cpus=cpus,host_load1=load,cpu_quota=self.cpu_quota,cpu_period=100000)
        memory=next(int(line.split()[1])*1024 for line in Path('/proc/meminfo').read_text().splitlines() if line.startswith('MemAvailable:'))
        need(memory>=8*1024**3,'at least 8GiB available RAM required for6GiB builder+host headroom')
        docker_root=self.docker('info','--format','{{.DockerRootDir}}').stdout.strip()
        for path in (parent,Path(docker_root)):
            fs=os.statvfs(path);need(fs.f_bavail*fs.f_frsize>=30*1024**3,'at least30GiB free disk required')
        driver=json.loads(self.docker('image','inspect','--format','{"Id":{{json .Id}},"Volumes":{{json (index .Config "Volumes")}}}',BUILDKIT).stdout)
        need(set(driver['Volumes'] or {})<={'/var/lib/buildkit'},'BuildKit driver has unexpected implicit volumes')
        self.proof.update(buildkit_image_id=driver['Id'],memory_available_bytes=memory,public_ca_sha256=sha(ca))
        need(self.docker('inspect',self.container_name,check=False).returncode!=0,'builder container already exists')
        need(self.docker('volume','inspect',self.volume,check=False).returncode!=0,'builder state volume already exists')
        self.root=parent/('helm450-image-'+self.run);self.root.mkdir(mode=0o700);self.work=self.root/'work';self.work.mkdir(mode=0o700)
        self.config=self.work/'docker-config';self.config.mkdir(mode=0o700)
        cfg=self.config/'config.json';cfg.write_text('{"auths":{"https://index.docker.io/v1/":{}}}\n');cfg.chmod(0o600)
        self.proof['output_directory']=str(self.root);self.receipt()
        ctx=self.work/'context';ctx.mkdir(mode=0o700)
        self.proof['verified_git_build_files']=extract_git_archive(a.repository,a.source_sha,ctx,self.deadline);original=(ctx/'infra/docker/server.Dockerfile').read_bytes()
        need(b'ENTRYPOINT ["/app/swiftregistry"]' in original and b'RegistryWorker' in original and b'USER app' in original,'production recipe contract changed')
        self.proof['production_recipe_sha256']=sha(original);self.proof['production_recipe_base64']=base64.b64encode(original).decode();self.proof['source_lock_sha256']=file_sha(ctx/'server/Package.resolved',self.deadline)
        cert=ctx/'helm450-public-ca.crt';need(not cert.exists(),'public CA path collides with tracked input');cert.write_bytes(ca)
        derivative=ctx/'infra/docker/server.helm450-test.Dockerfile';need(not derivative.exists(),'test recipe path exists')
        derivative.write_bytes(original+b'\n# TEST ONLY: public fixture trust; original app/Worker build unchanged.\nUSER root\nCOPY helm450-public-ca.crt /usr/local/share/ca-certificates/helm450-test.crt\nRUN command -v update-ca-certificates >/dev/null && update-ca-certificates\nUSER app\n')
        self.proof['test_recipe_sha256']=file_sha(derivative,self.deadline);self.receipt()
        self.engine_same();self.volume_attempted=True;self.proof['creation']['volume']['attempted']=True;self.receipt()
        self.docker('volume','create','--label',OWNER_LABEL+'='+self.run,self.volume);self.volume_created=True
        volume_data=json.loads(self.docker('volume','inspect',self.volume).stdout)[0];need(volume_data['Name']==self.volume and volume_data.get('Labels',{}).get(OWNER_LABEL)==self.run,'state creation identity mismatch')
        self.proof['creation']['volume']['confirmed']=True;self.receipt()
        self.builder_attempted=True;self.proof['creation']['builder']['attempted']=True;self.receipt()
        self.docker('buildx','create','--name',self.builder,'--driver','docker-container','--driver-opt','image='+BUILDKIT,'--driver-opt','memory=6g','--driver-opt','cpu-period=100000','--driver-opt','cpu-quota='+str(self.cpu_quota))
        self.proof['creation']['builder']['confirmed']=True;self.receipt()
        unique_builder_record(self.docker('buildx','ls','--format','{{json .}}').stdout,self.builder)
        self.container_attempted=True;self.proof['creation']['container']['attempted']=True;self.receipt()
        self.cid=self.docker('create','--pull=never','--name',self.container_name,'--label',OWNER_LABEL+'='+self.run,'--privileged','--memory','6g','--cpu-period','100000','--cpu-quota',str(self.cpu_quota),'--restart','no','--mount','type=volume,src='+self.volume+',dst=/var/lib/buildkit',BUILDKIT).stdout.strip()
        self.owned_container();self.proof['creation']['container']['confirmed']=True;self.receipt();self.docker('buildx','inspect',self.builder,'--bootstrap',timeout=60);self.owned_container()
        archive=self.root/'server-test.oci.tar';metadata=self.root/'build-metadata.json'
        self.proof['next_stage_outputs']=[str(archive),str(self.root/'ledger.json'),str(metadata)];self.receipt()
        self.engine_same()
        self.docker('buildx','build','--builder',self.builder,'--platform','linux/amd64','--provenance=mode=min','--tag','swiftregistry-helm-test:'+self.run,'--progress','plain','--metadata-file',str(metadata),'--label','org.opencontainers.image.revision='+a.source_sha,'--label',OWNER_LABEL+'='+self.run,'--output','type=oci,oci-mediatypes=true,dest='+str(archive),'-f',str(derivative),str(ctx),timeout=7200,stream=True)
        self.proof['oci']=inspect_oci(archive,self.deadline,a.source_sha,self.run)
        build_metadata=json.loads(metadata.read_text());need(build_metadata.get('containerimage.digest')==self.proof['oci']['root_descriptor_digest'],'export metadata/root digest mismatch')
        self.proof['passed']=True;self.receipt()
    def cleanup(self):
        self.deadline=time.monotonic()+180
        for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGHUP):signal.signal(sig,signal.SIG_IGN)
        if not self.root:return
        try:
            recover_builder(self.proof,self.docker,self.receipt)
            if self.work:shutil.rmtree(self.work);need(not self.work.exists(),'context/config remains')
            if not self.proof['passed']:
                for name in ('server-test.oci.tar','build-metadata.json'):(self.root/name).unlink(missing_ok=True)
            self.proof['outputs_retained_for_next_stage']=self.proof['passed'];self.receipt()
        except Exception:
            self.proof['cleanup_complete']=False;self.proof['cleanup_errors']=['recovery unverified; preserve state and ledger'];self.receipt();raise

def recovery_state_base():
    checkout=Path(os.environ['GITHUB_WORKSPACE']).absolute();workspace=checkout.parent
    temporary=Path(os.environ['RUNNER_TEMP']).absolute().resolve()
    need(checkout==checkout.resolve() and workspace.is_dir() and workspace.stat().st_uid==os.getuid() and
         not workspace.stat().st_mode&0o022 and workspace.name==checkout.name=='swiftregistry-io','foreign checkout parent')
    if os.environ.get('RUNNER_WORKSPACE'):
        need(Path(os.environ['RUNNER_WORKSPACE']).resolve()==workspace,'runner workspace disagrees with checkout parent')
    base=workspace/'.helm-image-proof-state';private_parent(base)
    requested=Path(os.environ['RECOVERY_BASE']).absolute()
    need(requested==base and requested==requested.resolve(),'foreign explicit recovery base')
    need(not base.is_relative_to(temporary) and not temporary.is_relative_to(base) and
         not base.is_relative_to(checkout),'recovery state overlaps temporary paths')
    return base

def private_receipt(path,limit):
    info=path.lstat()
    need(stat.S_ISREG(info.st_mode) and not path.is_symlink() and info.st_uid==os.getuid() and
         not info.st_mode&0o077 and info.st_nlink==1 and 0<info.st_size<=limit,'unowned recovery receipt')
    return json.loads(path.read_text())

def recover_owned_root(arguments):
    p=argparse.ArgumentParser();p.add_argument('--root',type=Path,required=True);p.add_argument('--source-sha',required=True);p.add_argument('--workflow-run',required=True);p.add_argument('--workflow-attempt',required=True);args=p.parse_args(arguments)
    root=args.root.absolute();base=recovery_state_base()
    need(not root.is_symlink() and root.resolve().parent==base and root.name.startswith('helm-image-proof-'+args.workflow_run+'-'+args.workflow_attempt+'-'),'foreign recovery root')
    need(root.stat().st_uid==os.getuid() and not root.stat().st_mode&0o077,'foreign recovery root ownership')
    marker=root/'owner.json';owner=private_receipt(marker,16384)
    need(owner['repository']=='object-so/swiftregistry-io' and owner['run']==args.workflow_run and owner['attempt']==args.workflow_attempt and owner['source']==args.source_sha,'foreign recovery marker')
    # The only private material is synthetic, and is removed even if Docker recovery is indeterminate.
    key=root/'test.key';need(not key.is_dir(),'ambiguous synthetic key');key.unlink(missing_ok=True)
    outputs=root/'outputs';names=list(outputs.iterdir()) if outputs.exists() else []
    need(len(names)<=1 and all(p.is_dir() and not p.is_symlink() and re.fullmatch('helm450-image-[0-9a-f]{32}',p.name) for p in names),'ambiguous recovery outputs')
    for directory in names:
        ledger=directory/'ledger.json';proof=private_receipt(ledger,JSON_LIMIT)
        need(directory.name=='helm450-image-'+proof['run'] and proof['source_sha']==args.source_sha and proof['engine_id']==owner['engine'],'foreign recovery ledger')
        need(owner['dockerHost'].startswith('unix:///'),'invalid original Docker endpoint')
        stage=Stage(argparse.Namespace(source_sha=args.source_sha));stage.endpoint=owner['dockerHost'];stage.engine=owner['engine'];stage.deadline=time.monotonic()+180
        stage.env.pop('DOCKER_CONTEXT',None);stage.env.pop('DOCKER_HOST',None)
        print(json.dumps({'run':proof['run'],'builder':proof['builder'],'container':proof.get('builder_container_id'),'state_volume':proof['state_volume'],'recovery_started':True}),flush=True)
        try:recover_builder(proof,stage.docker,lambda:durable_receipt(directory,proof))
        except Exception:print(json.dumps({'run':proof['run'],'cleanup_indeterminate':True,'ledger_retained':True}),flush=True);raise
    shutil.rmtree(root);need(not root.exists(),'owned recovery files remain')
    print(json.dumps({'profile':'IMAGEBUILD_ONLY','outer_files_absent':True,'runtime_cleanup_verified':True}))

def main():
    def cancelled(number,frame):raise SystemExit(128+number)
    for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGHUP):signal.signal(sig,cancelled)
    if sys.argv[1:2]==['recover-owned-root']:recover_owned_root(sys.argv[2:]);return
    p=argparse.ArgumentParser();p.add_argument('--execute',action='store_true');p.add_argument('--repository',type=Path,required=True);p.add_argument('--source-sha',required=True);p.add_argument('--public-ca',type=Path,required=True);p.add_argument('--output-parent',type=Path,required=True)
    args=p.parse_args();need(args.execute,'preparation prototype: explicit --execute required; no action performed')
    stage=Stage(args)
    try:stage.execute()
    except BaseException as error:stage.proof['error_type']=type(error).__name__;stage.receipt();raise
    finally:stage.cleanup()
    print(json.dumps(stage.proof))
if __name__=='__main__':
    try:main()
    except Exception as error:print('Image builder failed: '+type(error).__name__,file=sys.stderr);sys.exit(1)
