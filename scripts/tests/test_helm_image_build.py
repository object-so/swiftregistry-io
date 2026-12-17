import os,copy,hashlib,shutil,importlib.util,io,json,signal,subprocess,sys,tarfile,tempfile,types,unittest,time,threading
from pathlib import Path
from unittest import mock
P=Path(__file__).resolve().parents[1]/'helm-image-build.py'
spec=importlib.util.spec_from_file_location('builder_prototype',P);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)

def recovery_layout(directory):
 base=Path(directory).resolve();workspace=base/'swiftregistry-io';workspace.mkdir(mode=0o700)
 checkout=workspace/'swiftregistry-io';checkout.mkdir(mode=0o700)
 temporary=base/'_temp';temporary.mkdir(mode=0o700)
 state=workspace/'.helm-image-proof-state';state.mkdir(mode=0o700)
 return state,{'RECOVERY_BASE':str(state),'GITHUB_WORKSPACE':str(checkout),'RUNNER_TEMP':str(temporary)}


def fixture(path,mode='valid',legacy=False):
 blobs={}
 def add(value,media):
  data=value if isinstance(value,bytes) else json.dumps(value,separators=(',',':')).encode();digest='sha256:'+hashlib.sha256(data).hexdigest();blobs[digest]=data
  return {'mediaType':media,'digest':digest,'size':len(data)}
 layer_bytes=b'actual-test-layer' if mode!='zero-data' else b''
 rootfs={'type':'layers','diff_ids':['sha256:'+hashlib.sha256(layer_bytes).hexdigest()]}
 labels={'org.opencontainers.image.revision':'c'*40 if mode=='wrong-source' else 'a'*40,m.OWNER_LABEL:'d'*32 if mode=='wrong-owner' else 'b'*32}
 if mode=='missing-labels':labels={}
 config=add({'rootfs':rootfs,'os':'linux','architecture':'arm64' if mode=='wrong-platform' else 'amd64','config':{'Entrypoint':['/app/swiftregistry'],'Cmd':['serve'],'User':'app','Labels':labels}},m.CONFIG)
 layer=add(layer_bytes,'application/vnd.oci.image.layer.v1.tar')
 runtime=add({'schemaVersion':2,'mediaType':m.MANIFEST,'config':config,'layers':[layer]},m.MANIFEST)
 statement=add({'_type':'https://in-toto.io/Statement/v1','subject':[] if mode=='empty-subject' else [{'name':'test','digest':{'sha256':('f'*64 if mode=='wrong-subject' else runtime['digest'].split(':')[1])}}],'predicateType':'https://slsa.dev/provenance/v0.2','predicate':{}},m.INTOTO)
 ac=add({'os':'unknown','architecture':'unknown'} if legacy else {},m.CONFIG if legacy else 'application/vnd.oci.empty.v1+json')
 av={'schemaVersion':2,'mediaType':m.MANIFEST,'config':ac,'layers':[statement]}
 if not legacy:av.update(artifactType='application/vnd.docker.attestation.manifest.v1+json',subject=runtime)
 att=add(av,m.MANIFEST)
 if legacy:att.update(annotations={'vnd.docker.reference.type':'attestation-manifest','vnd.docker.reference.digest':runtime['digest']})
 children=[runtime,att]
 if mode=='ambiguous':
  cfg=add({'rootfs':rootfs,'os':'linux','architecture':'amd64','config':{'Entrypoint':['/app/swiftregistry'],'Cmd':['serve'],'User':'app','Labels':{'variant':'second'}}},m.CONFIG)
  children.append(add({'schemaVersion':2,'mediaType':m.MANIFEST,'config':cfg,'layers':[layer]},m.MANIFEST))
 nested=add({'schemaVersion':2,'mediaType':m.INDEX,'manifests':children},m.INDEX)
 root={'schemaVersion':2,'mediaType':m.INDEX,'manifests':[] if mode=='no-images' else [nested]}
 data={'oci-layout':b'{"imageLayoutVersion":"1.0.0"}','index.json':json.dumps(root).encode(),**{'blobs/sha256/'+d.split(':')[1]:v for d,v in blobs.items()}}
 if mode=='tampered':data['blobs/sha256/'+layer['digest'].split(':')[1]]=b'tampered'
 with tarfile.open(path,'w') as archive:
  for name,value in data.items():
   item=tarfile.TarInfo(name);item.size=len(value);archive.addfile(item,io.BytesIO(value))
 return runtime,config,nested

class Checks(unittest.TestCase):
 def test_exact_duplicate_buildx_records_describe_one_builder(self):
  name='owned-builder';record={'Name':name,'Driver':'docker-container','Nodes':[{'Name':name+'0','Endpoint':'unix:///owned.sock'}],'Current':True}
  raw=json.dumps(record)
  for listing in (raw,raw+'\n'+raw,raw+'\n'+json.dumps(record,sort_keys=True)):
   self.assertEqual(m.unique_builder_record(listing,name),record)
 def test_conflicting_buildx_duplicates_remain_rejected(self):
  name='owned-builder';record={'Name':name,'Driver':'docker-container','Nodes':[{'Name':name+'0','Endpoint':'unix:///owned.sock'}],'Current':True}
  for altered in [dict(record,Driver='docker'),dict(record,Current=False),dict(record,Nodes=[{'Name':name+'1'}]),dict(record,Nodes=[{'Name':name+'0','Endpoint':'unix:///foreign.sock'}])]:
   with self.subTest(altered=altered),self.assertRaises(m.Rejected):m.unique_builder_record(json.dumps(record)+'\n'+json.dumps(altered),name)
 def test_missing_or_wrong_buildx_identity_remains_rejected(self):
  for rows in ([],[{'Name':'foreign','Driver':'docker-container','Nodes':[{'Name':'foreign0'}]}],[{'Name':'owned','Driver':'docker','Nodes':[{'Name':'owned0'}]}],[{'Name':'owned','Driver':'docker-container','Nodes':[{'Name':'foreign0'}]}]):
   with self.subTest(rows=rows),self.assertRaises(m.Rejected):m.unique_builder_record('\n'.join(map(json.dumps,rows)),'owned')
 def test_oci_provenance_and_manifest_are_not_config_digest(self):
  for legacy in [False,True]:
   with self.subTest(legacy=legacy),tempfile.TemporaryDirectory() as temp:
    path=Path(temp)/'image.tar';runtime,config,index=fixture(path,legacy=legacy);result=m.inspect_oci(path,time.monotonic()+10,'a'*40,'b'*32)
    self.assertEqual(result['runtime_manifest_digest'],runtime['digest'])
    self.assertEqual(result['root_descriptor_digest'],index['digest'])
    self.assertEqual(result['config_digest'],config['digest'])
    self.assertNotEqual(result['runtime_manifest_digest'],result['config_digest'])
    self.assertEqual(result['provenance_statements'],1)
    with self.assertRaises(m.Rejected):m.inspect_oci(path,0,'a'*40,'b'*32)
 def test_tamper_wrong_platform_ambiguity_empty_images_and_data_rejected(self):
  for mode in ['tampered','wrong-platform','ambiguous','no-images','zero-data','wrong-source','wrong-owner','missing-labels','empty-subject','wrong-subject']:
   with self.subTest(mode=mode),tempfile.TemporaryDirectory() as temp:
    path=Path(temp)/'image.tar';fixture(path,mode)
    with self.assertRaises(m.Rejected):m.inspect_oci(path,time.monotonic()+10,'a'*40,'b'*32)
 def test_owned_builder_rejects_foreign_identity_and_resource_changes(self):
  stage=m.Stage(types.SimpleNamespace(source_sha='a'*40));stage.cpu_quota=400000;stage.proof['buildkit_image_id']='sha256:driver'
  data={'Id':'owned','Name':'/'+stage.container_name,'Image':'sha256:driver','Config':{'Image':m.BUILDKIT,'Labels':{m.OWNER_LABEL:stage.run}},'Mounts':[{'Type':'volume','Name':stage.volume,'Destination':'/var/lib/buildkit'}],'HostConfig':{'Memory':6*1024**3,'CpuQuota':400000,'CpuPeriod':100000}}
  stage.docker=lambda *a,**kw:types.SimpleNamespace(stdout=json.dumps([data]))
  for quota in [300000,400000]:
   stage.cpu_quota=quota;data['HostConfig']['CpuQuota']=quota;stage.owned_container()
  for mode in ['preexisting','label','image','volume','memory','quota']:
   old=copy.deepcopy(data);old_before=set(stage.before)
   if mode=='preexisting':stage.before.add('owned')
   if mode=='label':data['Config']['Labels'][m.OWNER_LABEL]='foreign'
   if mode=='image':data['Image']='foreign'
   if mode=='volume':data['Mounts'][0]['Name']='foreign'
   if mode=='memory':data['HostConfig']['Memory']=12*1024**3
   if mode=='quota':data['HostConfig']['CpuQuota']=500000
   with self.subTest(mode=mode),self.assertRaises(m.Rejected):stage.owned_container()
   data=old;stage.before=old_before
 def test_timeout_reclaims_owned_fake_client_descendant(self):
  def alive(pid):
   if Path('/proc').is_dir():
    try:return Path('/proc',str(pid),'stat').read_text().rsplit(')',1)[1].split()[0] not in ('Z','X')
    except (FileNotFoundError,ProcessLookupError):return False
   self.assertIsNotNone(shutil.which('ps'),'Non-Linux fixture requires ps; never skip')
   result=subprocess.run(['ps','-p',str(pid),'-o','stat='],capture_output=True,text=True)
   return result.returncode==0 and result.stdout.strip() and not result.stdout.strip().startswith('Z')
  with tempfile.TemporaryDirectory(prefix='helm450-process-check-') as temp:
   root=Path(temp);root.chmod(0o700);token='helm450-child-'+m.uuid.uuid4().hex
   child_code='import signal,time;signal.signal(signal.SIGTERM,signal.SIG_IGN);time.sleep(8)'
   script='#!'+sys.executable+'\nimport os,subprocess,sys,time\nfrom pathlib import Path\nroot=Path(__file__).parent\n'
   script+="if 'normal' in sys.argv: print('stdout');print('stderr',file=sys.stderr);sys.exit(7)\n"
   script+='child=subprocess.Popen('+repr([sys.executable,'-c',child_code,token])+',stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\n'
   script+="(root/'child.pid').write_text(str(child.pid))\ntime.sleep(8)\n"
   binary=root/'docker';binary.write_text(script);binary.chmod(0o700)
   stage=m.Stage(types.SimpleNamespace(source_sha='a'*40));stage.env=dict(os.environ,PATH=str(root)+os.pathsep+os.defpath)
   child=None
   try:
    normal=stage.docker('normal',check=False)
    self.assertEqual((normal.returncode,normal.stdout.strip(),normal.stderr.strip()),(7,'stdout','stderr'))
    with self.assertRaises(subprocess.TimeoutExpired):stage.docker('fake-build',timeout=1)
    child=int((root/'child.pid').read_text())
    until=time.monotonic()+1
    while alive(child) and time.monotonic()<until:time.sleep(.05)
    self.assertFalse(alive(child),'Owned fake buildx descendant survived its client timeout')
    (root/'child.pid').unlink();child=None
    actual_popen=m.subprocess.Popen
    def cancelled_client(*args,**kwargs):
     process=actual_popen(*args,**kwargs)
     if args[0][0]!='docker':return process # only cancel the owned client, not macOS inventory ps
     communicate=process.communicate;first=[True]
     def interrupt_once(*a,**kw):
      if first[0]:
       first[0]=False;until=time.monotonic()+1
       while not (root/'child.pid').exists() and time.monotonic()<until:time.sleep(.02)
       self.assertTrue((root/'child.pid').exists());time.sleep(.1)
       raise SystemExit(143)
      return communicate(*a,**kw)
     process.communicate=interrupt_once
     return process
    with mock.patch.object(m.subprocess,'Popen',side_effect=cancelled_client):
     with self.assertRaises(SystemExit) as stopped:stage.docker('fake-build',timeout=10)
    self.assertEqual(stopped.exception.code,143)
    child=int((root/'child.pid').read_text());self.assertFalse(alive(child),'Owned descendant survived cancellation')
   finally:
    if child is None and (root/'child.pid').exists():child=int((root/'child.pid').read_text())
    if child and alive(child):
     try:command=Path('/proc',str(child),'cmdline').read_bytes().decode(errors='replace') if Path('/proc').is_dir() else subprocess.check_output(['ps','-p',str(child),'-o','command='],text=True)
     except (FileNotFoundError,ProcessLookupError):command=''
     if command:
      self.assertIn(token,command)
      try:os.kill(child,signal.SIGKILL)
      except ProcessLookupError:pass
     else:self.assertFalse(alive(child),'live owned child has no identity')

 def test_reaped_or_unwaitable_leader_never_signals_reused_group(self):
  for mode in ('reaped','unwaitable','unregistered'):
   with self.subTest(mode=mode):
    process=types.SimpleNamespace(pid=424242,_helm_owned_session=None if mode=='unregistered' else 424242,returncode=0 if mode=='reaped' else None,
                                  communicate=mock.Mock(return_value=('','')))
    with mock.patch.object(m.os,'getpgid',return_value=process.pid),mock.patch.object(m.os,'getsid',return_value=process.pid),mock.patch.object(m.os,'waitid',side_effect=ChildProcessError),mock.patch.object(m,'live_group_members',side_effect=[{999999:'foreign'}, {}, {}, {}]),mock.patch.object(m.os,'killpg') as kill:
     with self.assertRaises(m.Rejected):m.stop_group(process)
     kill.assert_not_called()

 def test_sigint_at_factory_return_is_replayed_after_caller_owns_process(self):
  with tempfile.TemporaryDirectory(prefix='helm450-handoff-') as temp:
   root=Path(temp);token='helm450-handoff-'+m.uuid.uuid4().hex;pidfile=root/'child.pid'
   child_code='import os,signal,time;from pathlib import Path;signal.signal(signal.SIGTERM,signal.SIG_IGN);Path('+repr(str(pidfile))+').write_text(str(os.getpid()));time.sleep(30)'
   script='#!'+sys.executable+'\nimport subprocess,time\nsubprocess.Popen('+repr([sys.executable,'-c',child_code,token])+',stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\ntime.sleep(30)\n'
   binary=root/'docker';binary.write_text(script);binary.chmod(0o700)
   stage=m.Stage(types.SimpleNamespace(source_sha='a'*40));stage.env=dict(os.environ,PATH=str(root)+os.pathsep+os.defpath)
   factory=m.owned_process;actual_stop=m.stop_group;created=[]
   def interrupt_return(*args,**kwargs):
    process=factory(*args,**kwargs);created.append(process);until=time.monotonic()+2
    while not pidfile.exists() and time.monotonic()<until:time.sleep(.01)
    self.assertTrue(pidfile.exists())
    os.kill(os.getpid(),signal.SIGINT)
    return process
   previous=signal.signal(signal.SIGINT,signal.default_int_handler)
   try:
    with mock.patch.object(m,'owned_process',side_effect=interrupt_return),mock.patch.object(m,'stop_group',wraps=actual_stop) as stopped:
     with self.assertRaises(KeyboardInterrupt):stage.docker('handoff',timeout=10)
     self.assertEqual(stopped.call_count,1,'Caller lost child before assigning its cleanup owner')
    self.assertEqual(created[0].returncode,-signal.SIGTERM,'Child must not inherit blocked TERM')
    self.assertFalse(m.live_group_members(created[0].pid,time.monotonic()+1))
    self.assertIs(signal.getsignal(signal.SIGINT),signal.default_int_handler)
   finally:
    signal.signal(signal.SIGINT,previous)
    for process in created:
     if process.returncode is None:actual_stop(process)

 def test_keyboard_interrupt_private_wait_keeps_original_child_pinned(self):
  with tempfile.TemporaryDirectory(prefix='helm450-keyboard-') as temp:
   root=Path(temp);token='helm450-keyboard-'+m.uuid.uuid4().hex;pidfile=root/'child.pid';ready=root/'observer.ready'
   child_code='import os,signal,time;from pathlib import Path;signal.signal(signal.SIGTERM,signal.SIG_IGN);Path('+repr(str(pidfile))+').write_text(str(os.getpid()));time.sleep(8)'
   script='#!'+sys.executable+'\nimport os,signal,subprocess,sys,time\nfrom pathlib import Path\n'
   script+='subprocess.Popen('+repr([sys.executable,'-c',child_code,token])+',stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\n'
   script+='until=time.monotonic()+2\nwhile not Path('+repr(str(ready))+').exists() or not Path('+repr(str(pidfile))+').exists():\n if time.monotonic()>until:sys.exit(9)\n time.sleep(.01)\n'
   script+='os.kill(os.getppid(),signal.SIGINT)\ntime.sleep(.05)\nsys.exit(42)\n'
   binary=root/'docker';binary.write_text(script);binary.chmod(0o700)
   stage=m.Stage(types.SimpleNamespace(source_sha='a'*40));stage.env=dict(os.environ,PATH=str(root)+os.pathsep+os.defpath)
   factory=m.owned_process;captured=[];anchors=[];actual_pin=m.pinned_child
   def prepared(*args,**kwargs):
    process=factory(*args,**kwargs);captured.append(process);communicate=process.communicate
    def drain(*a,**kw):ready.write_text('ready');return communicate(*a,**kw)
    process.communicate=drain;return process
   def anchor(process):
    event=actual_pin(process);anchors.append((process.returncode,None if event is None else event.si_status));return event
   previous=signal.signal(signal.SIGINT,signal.default_int_handler)
   try:
    with mock.patch.object(m,'owned_process',side_effect=prepared),mock.patch.object(m,'pinned_child',side_effect=anchor):
     with self.assertRaises(KeyboardInterrupt):stage.docker('interrupt',timeout=10)
    self.assertEqual(captured[0]._helm_observed_returncode,42)
    self.assertTrue(anchors);self.assertTrue(all(code is None for code,status in anchors))
    self.assertIn((None,42),anchors)
    self.assertEqual(captured[0].returncode,42)
    self.assertTrue(captured[0]._helm_group_stopped)
   finally:
    signal.signal(signal.SIGINT,previous)
    if pidfile.exists():
     child=int(pidfile.read_text())
     try:
      command=Path('/proc',str(child),'cmdline').read_bytes().decode(errors='replace') if Path('/proc').is_dir() else subprocess.check_output(['/bin/ps','-p',str(child),'-o','command='],text=True,timeout=1)
      if command:
       self.assertIn(token,command)
       try:os.kill(child,signal.SIGKILL)
       except ProcessLookupError:pass
     except (FileNotFoundError,ProcessLookupError,subprocess.CalledProcessError):pass
    for process in captured:process.communicate(timeout=1)

 def test_stop_group_waits_for_delayed_sigkill_delivery(self):
  with tempfile.TemporaryDirectory(prefix='helm450-delayed-kill-') as temp:
   root=Path(temp);token='helm450-delayed-'+m.uuid.uuid4().hex;pidfile=root/'child.pid'
   code='import os,signal,time;from pathlib import Path;signal.signal(signal.SIGTERM,signal.SIG_IGN);Path('+repr(str(pidfile))+').write_text(str(os.getpid()));time.sleep(8)'
   leader='import subprocess;subprocess.Popen('+repr([sys.executable,'-c',code,token])+',stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)'
   process=m.owned_process([sys.executable,'-c',leader],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
   child=None;timers=[];kills=[];actual_killpg=os.killpg
   def alive(pid):
    if Path('/proc').is_dir():
     try:return Path('/proc',str(pid),'stat').read_text().rsplit(')',1)[1].split()[0] not in ('Z','X')
     except (FileNotFoundError,ProcessLookupError):return False
    result=subprocess.run(['/bin/ps','-p',str(pid),'-o','stat='],capture_output=True,text=True,timeout=1)
    return result.returncode==0 and bool(result.stdout.strip()) and not result.stdout.strip().startswith(('Z','X'))
   def deliver():
    if alive(child) and os.getpgid(child)==process.pid:actual_killpg(process.pid,signal.SIGKILL)
   def delayed(group,sig):
    self.assertEqual(group,process.pid)
    if sig==signal.SIGKILL:
     kills.append(time.monotonic());timer=threading.Timer(.05,deliver);timers.append(timer);timer.start()
    else:actual_killpg(group,sig)
   try:
    until=time.monotonic()+1
    while not pidfile.exists() and time.monotonic()<until:time.sleep(.01)
    self.assertTrue(pidfile.exists());child=int(pidfile.read_text());self.assertEqual(os.getpgid(child),process.pid)
    self.assertEqual(m.wait_without_reaping(process,time.monotonic()+1,1),0)
    self.assertIsNone(process.returncode)
    with mock.patch.object(m.os,'killpg',side_effect=delayed):m.stop_group(process)
    self.assertEqual(len(kills),1)
    self.assertFalse(alive(child),'stop_group returned before owned SIGKILL completion')
   finally:
    for timer in timers:timer.join(timeout=1)
    if child and alive(child):
     try:command=Path('/proc',str(child),'cmdline').read_bytes().decode(errors='replace') if Path('/proc').is_dir() else subprocess.check_output(['/bin/ps','-p',str(child),'-o','command='],text=True,timeout=1)
     except (FileNotFoundError,ProcessLookupError):command=''
     if command:
      self.assertIn(token,command)
      try:os.kill(child,signal.SIGKILL)
      except ProcessLookupError:pass
     else:self.assertFalse(alive(child),'live owned child has no identity')
    process.communicate(timeout=1)

 def test_esrch_is_accepted_only_after_group_quiescence_is_verified(self):
  for remains_live in (False,True):
   with self.subTest(remains_live=remains_live):
    process=m.owned_process([sys.executable,'-c','raise SystemExit(42)'],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    try:
     m.wait_without_reaping(process,time.monotonic()+2)
     def inventory(*args):return {process.pid:'owned'} if remains_live else {}
     with mock.patch.object(m,'live_group_members',side_effect=[{process.pid:'owned'},*([{}]*4)] if not remains_live else inventory),mock.patch.object(m.os,'killpg',side_effect=ProcessLookupError):
      if remains_live:
       with self.assertRaises(m.Rejected):m.stop_group(process)
      else:
       m.stop_group(process)
       self.assertTrue(process._helm_group_stopped)
       self.assertEqual(process.returncode,42)
    finally:process.communicate(timeout=1)

 def test_shared_host_preflight_preserves_foreign_and_rejects_overcapacity(self):
  class ReachedArchive(Exception):pass
  foreign=['foreign-'+str(i) for i in range(18)]
  for cores,load,memory,free,expected in [(4,.6,9*1024**3,181*1024**3,300000),(8,.6,9*1024**3,181*1024**3,400000),(4,3.01,9*1024**3,181*1024**3,None),(3,.1,9*1024**3,181*1024**3,None),(4,.1,7*1024**3,181*1024**3,None),(4,.1,9*1024**3,29*1024**3,None)]:
   with self.subTest(cores=cores,load=load,memory=memory,free=free),tempfile.TemporaryDirectory() as temp:
    stage=m.Stage(types.SimpleNamespace(source_sha='a'*40,repository=Path(temp),public_ca=Path(temp)/'ca',output_parent=Path(temp)))
    calls=[]
    def fake(*args,**kwargs):
     calls.append(args);output='';rc=0
     if args[:2]==('context','inspect'):output='unix:///fixture.sock'
     elif args[0]=='info':output='engine' if args[-1]=='{{.ID}}' else 'linux/amd64' if args[-1]=='{{.OSType}}/{{.Architecture}}' else temp
     elif args[0]=='ps':output='\n'.join(foreign)
     elif args[:2]==('image','inspect'):output=json.dumps({'Id':'sha256:driver','Volumes':None})
     elif args[0]=='inspect' or args[:2]==('volume','inspect'):rc=1
     else:raise AssertionError('unexpected mutation before archive')
     return types.SimpleNamespace(stdout=output,stderr='',returncode=rc)
    stage.docker=fake;error=None
    with mock.patch.object(m.subprocess,'check_output',return_value='a'*40),mock.patch.object(m,'public_ca',return_value=b'public-ca'),mock.patch.object(m,'private_parent',return_value=Path(temp)),mock.patch.object(m.Path,'read_text',return_value='MemAvailable: '+str(memory//1024)+' kB\n'),mock.patch.object(m.os,'cpu_count',return_value=cores),mock.patch.object(m.os,'getloadavg',return_value=(load,load,load)),mock.patch.object(m.os,'statvfs',return_value=types.SimpleNamespace(f_bavail=free,f_frsize=1)),mock.patch.object(m,'extract_git_archive',side_effect=ReachedArchive):
     try:stage.execute()
     except BaseException as problem:error=problem
    if expected is None:
     self.assertIsInstance(error,m.Rejected);self.assertIsNone(stage.root)
    else:
     self.assertIsInstance(error,ReachedArchive)
     self.assertEqual(stage.cpu_quota,expected)
     self.assertEqual(stage.before,set(foreign))
    self.assertFalse(stage.volume_attempted or stage.container_attempted or stage.builder_attempted)
    self.assertFalse(any(call[0] in {'create','rm','buildx'} or call[:2] in {('volume','create'),('volume','rm')} for call in calls))

 def test_subject_ca_true_lure_is_not_a_ca_extension(self):
  self.assertIsNotNone(shutil.which('openssl'),'OpenSSL CLI is required (normally ca-certificates dependency); do not skip/install globally')
  with tempfile.TemporaryDirectory(prefix='helm450-ca-check-') as temp:
   root=Path(temp);root.chmod(0o700)
   for actual_ca in [False,True]:
    with self.subTest(actual_ca=actual_ca):
     key=root/('key-'+str(actual_ca)+'.pem');cert=root/('cert-'+str(actual_ca)+'.pem')
     previous=os.umask(0o077)
     try:
      subprocess.run(['openssl','req','-x509','-newkey','rsa:2048','-nodes','-days','1','-subj','/CN=CA:TRUE','-addext','basicConstraints=critical,CA:'+('TRUE' if actual_ca else 'FALSE'),'-keyout',str(key),'-out',str(cert)],capture_output=True,check=True,timeout=20)
     finally:os.umask(previous)
     self.assertEqual(key.stat().st_mode & 0o777,0o600)
     if actual_ca:self.assertEqual(m.public_ca(cert),cert.read_bytes())
     else:
      with self.assertRaises(m.Rejected):m.public_ca(cert)

 def test_failure_cleanup_runs_and_private_key_rejected_before_external_calls(self):
  calls=[];stage=types.SimpleNamespace(proof={},execute=lambda:(_ for _ in ()).throw(m.Rejected('failure')),receipt=lambda:None,cleanup=lambda:calls.append('cleanup'))
  previous={sig:signal.getsignal(sig) for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGHUP)}
  try:
   with mock.patch.object(m,'Stage',return_value=stage),mock.patch.object(sys,'argv',['prototype','--execute','--repository','unused','--source-sha','a'*40,'--public-ca','unused','--output-parent','unused']):
    with self.assertRaises(m.Rejected):m.main()
  finally:
   for sig,value in previous.items():signal.signal(sig,value)
  self.assertEqual(calls,['cleanup'])
  with tempfile.TemporaryDirectory() as temp:
   path=Path(temp)/'ca.pem';path.write_bytes(b'-----BEGIN PRIVATE KEY-----\nnot-public\n')
   with mock.patch.object(m.subprocess,'run',side_effect=AssertionError('external command must not run')):
    with self.assertRaises(m.Rejected):m.public_ca(path)
  compile(P.read_text(),str(P),'exec')

class WorkflowChecks(unittest.TestCase):
 def workflow(self):
  import yaml
  root=Path(__file__).resolve().parents[2]
  return yaml.load((root/'.github/workflows/helm-image-proof.yml').read_text(),Loader=yaml.BaseLoader)
 def test_main_only_api_gate_rejects_stale_failed_and_all_skipped(self):
  import yaml
  workflow=self.workflow()
  self.assertEqual(set(workflow['on']),{'workflow_dispatch'})
  for job in workflow['jobs'].values():
   for guard in ["github.event_name == 'workflow_dispatch'","github.repository == 'object-so/swiftregistry-io'","github.ref == 'refs/heads/main'"]:self.assertIn(guard,job['if'])
  metadata=workflow['jobs']['metadata'];self.assertEqual(metadata['runs-on'],{'group': 'Default', 'labels': ['self-hosted','Linux','X64','pr-ci']});self.assertTrue(all(step.get('uses','').startswith('actions/github-script@') and 'run' not in step for step in metadata['steps']))
  self.assertEqual(workflow['jobs']['image']['runs-on'],{'group': 'Default', 'labels': ['self-hosted','Linux','X64','pr-ci','tabris']})
  script=metadata['steps'][0]['with']['script']
  harness=r'''
const assert=require('node:assert/strict'),mode=process.env.MODE,sha='a'.repeat(40),output=[];
const jobs=[{name:'changes',status:'completed',conclusion:'success'},{name:'ci-success',status:'completed',conclusion:'success'},{name:'lint',status:'completed',conclusion:mode==='all-skipped'?'skipped':mode==='failed'?'failure':'success'}];
const github={rest:{repos:{async get(){return {data:{full_name:mode==='wrong-name'?'other/repo':'object-so/swiftregistry-io',id:mode==='wrong-id'?1:1272325479,default_branch:mode==='wrong-default'?'topic':'main',private:mode!=='valid-public',allow_forking:mode==='valid-public'}}},async getBranch(){return {data:{commit:{sha:mode==='stale'?'b'.repeat(40):sha}}}}},actions:{async listWorkflowRuns(){return {data:{workflow_runs:[{id:1,run_attempt:1,head_sha:sha,head_branch:'main',event:'push',status:'completed',conclusion:'success'}]}}},listJobsForWorkflowRunAttempt(){}}},async paginate(){return jobs}};
(async()=>{let error;try{await new (Object.getPrototypeOf(async function(){}).constructor)('github','context','core',SCRIPT)(github,{repo:{owner:'object-so',repo:'swiftregistry-io'},sha},{setOutput(k,v){output.push([k,v])},info(){}})}catch(e){error=e}
const accepted=['valid-public','valid-private'].includes(mode);assert.equal(Boolean(error),!accepted);assert.equal(output.length,accepted?1:0);})().catch(e=>{console.error(e);process.exitCode=1});
'''.replace('SCRIPT',json.dumps(script))
  for mode in ['valid-public','valid-private','wrong-name','wrong-id','wrong-default','stale','failed','all-skipped']:
   with self.subTest(mode=mode):
    result=subprocess.run([os.environ.get('CI_NODE_BINARY','node'),'-e',harness],env=dict(os.environ,MODE=mode),capture_output=True,timeout=10)
    self.assertEqual(result.returncode,0,result.stderr)
 def test_previous_recovery_state_blocks_new_external_operations(self):
  script=next(step for step in self.workflow()['jobs']['image']['steps'] if step.get('id')=='owned')['with']['script']
  harness=r'''
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const base=fs.realpathSync(process.env.FIXTURE_ROOT),parent=path.join(base,'swiftregistry-io'),workspace=path.join(parent,'swiftregistry-io'),temp=path.join(base,'_temp');
fs.mkdirSync(workspace,{recursive:true,mode:0o700});fs.mkdirSync(temp,{mode:0o700});
const state=path.join(parent,'.helm-image-proof-state');fs.mkdirSync(state,{mode:0o700});
const old=path.join(state,process.env.MODE==='unknown'?'unknown-entry':'helm-image-proof-9-1-prior');fs.mkdirSync(old,{mode:0o700});
const ledger=path.join(old,'ledger.json');fs.writeFileSync(ledger,'indeterminate',{mode:0o600});
delete process.env.RUNNER_WORKSPACE;delete process.env.DOCKER_CONTEXT;delete process.env.DOCKER_HOST;
Object.assign(process.env,{GITHUB_WORKSPACE:workspace,RUNNER_TEMP:temp,GITHUB_REPOSITORY:'object-so/swiftregistry-io',GITHUB_RUN_ID:'12',GITHUB_RUN_ATTEMPT:'1',SOURCE_SHA:'b'.repeat(40)});
let calls=0;const outputs=[];
const child={execFileSync(command,args){calls++;if(command==='docker')return args[0]==='context'?'unix:///fixture.sock':'engine';assert.equal(command,'openssl');fs.writeFileSync(args[args.indexOf('-keyout')+1],'synthetic-private');fs.writeFileSync(args[args.indexOf('-out')+1],'synthetic-public');return '';}};
(async()=>{let error;try{await new (Object.getPrototypeOf(async function(){}).constructor)('require','core',SCRIPT)(name=>name==='node:child_process'?child:require(name),{setOutput(...args){outputs.push(args);}});}catch(e){error=e;}
assert.ok(error&&/previous execution/.test(error.message),'New execution ignored preserved recovery state');assert.equal(calls,0);assert.deepEqual(outputs,[]);assert.deepEqual(fs.readdirSync(state),[path.basename(old)]);assert.equal(fs.readFileSync(ledger,'utf8'),'indeterminate');
})().catch(error=>{console.error(error);process.exitCode=1});
'''.replace('SCRIPT',json.dumps(script))
  for mode in ['known','unknown']:
   with self.subTest(mode=mode),tempfile.TemporaryDirectory() as directory:
    result=subprocess.run([os.environ.get('CI_NODE_BINARY','node'),'-e',harness],env=dict(os.environ,FIXTURE_ROOT=directory,MODE=mode),capture_output=True,timeout=10)
    self.assertEqual(result.returncode,0,result.stderr)

 def test_runner_temp_cleanup_preserves_durable_recovery_root(self):
  workflow=self.workflow();script=next(step for step in workflow['jobs']['image']['steps'] if step.get('id')=='owned')['with']['script']
  harness=r"""
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const base=fs.realpathSync(process.env.FIXTURE_ROOT),parent=path.join(base,'swiftregistry-io'),workspace=path.join(parent,'swiftregistry-io'),temporary=path.join(base,'_temp');
fs.mkdirSync(workspace,{recursive:true,mode:0o700});fs.mkdirSync(temporary,{mode:0o700});
delete process.env.RUNNER_WORKSPACE;process.env.GITHUB_WORKSPACE=workspace;process.env.RUNNER_TEMP=temporary;
process.env.GITHUB_REPOSITORY='object-so/swiftregistry-io';process.env.GITHUB_RUN_ID='12';process.env.GITHUB_RUN_ATTEMPT='1';process.env.SOURCE_SHA='a'.repeat(40);delete process.env.DOCKER_CONTEXT;delete process.env.DOCKER_HOST;
const child={execFileSync(command,args){if(command==='docker'){if(args[0]==='context')return 'unix:///fixture.sock';if(args.includes('info'))return 'engine';throw new Error('Unexpected Docker command');}assert.equal(command,'openssl');fs.writeFileSync(args[args.indexOf('-keyout')+1],'synthetic-private');fs.writeFileSync(args[args.indexOf('-out')+1],'synthetic-public');return '';}};
const outputs={};
(async()=>{await new (Object.getPrototypeOf(async function(){}).constructor)('require','core',SCRIPT)(name=>name==='node:child_process'?child:require(name),{setOutput(k,v){outputs[k]=v;}});
const root=outputs.directory,ledger=path.join(root,'outputs','ledger.json');fs.writeFileSync(ledger,'indeterminate');
fs.rmSync(temporary,{recursive:true});
assert.ok(fs.existsSync(ledger),'RUNNER_TEMP cleanup removed recovery evidence');
assert.equal(path.dirname(root),path.join(parent,'.helm-image-proof-state'));assert.equal(fs.statSync(path.dirname(root)).mode&0o777,0o700);
})().catch(error=>{console.error(error);process.exitCode=1});
""".replace('SCRIPT',json.dumps(script))
  with tempfile.TemporaryDirectory() as directory:
   result=subprocess.run([os.environ.get('CI_NODE_BINARY','node'),'-e',harness],env=dict(os.environ,FIXTURE_ROOT=directory),capture_output=True,timeout=10)
   self.assertEqual(result.returncode,0,result.stderr)

 def test_cleanup_removes_owned_files_but_refuses_foreign_or_symlink(self):
  workflow=self.workflow();step=next(x for x in workflow['jobs']['image']['steps'] if x.get('name')=='Reclaim owned image proof files and interrupted builder')
  self.assertIn('always()',step['if']);self.assertIn('recover-owned-root',step['run'])
  for mode in ['owned','foreign','symlink','ambiguous']:
   with self.subTest(mode=mode),tempfile.TemporaryDirectory() as directory:
    base,recovery_env=recovery_layout(directory);real=base/'helm-image-proof-12-1-fixture';real.mkdir(mode=0o700);(real/'outputs').mkdir()
    (real/'owner.json').write_text(json.dumps({'repository':'other/repo' if mode=='foreign' else 'object-so/swiftregistry-io','run':'12','attempt':'1','source':'a'*40,'dockerHost':'unix:///fixture.sock','engine':'engine'}))
    (real/'owner.json').chmod(0o600)
    (real/'test.key').write_text('synthetic-private');keep=base/'foreign.keep';keep.write_text('preserve')
    if mode=='ambiguous':(real/'outputs'/'foreign').mkdir();(real/'outputs'/'foreign'/'keep').write_text('preserve')
    root=real
    if mode=='symlink':root=base/'helm-image-proof-12-1-link';root.symlink_to(real)
    args=['--root',str(root),'--source-sha','a'*40,'--workflow-run','12','--workflow-attempt','1']
    with mock.patch.dict(os.environ,recovery_env,clear=True):
     if mode=='owned':m.recover_owned_root(args)
     else:
      with self.assertRaises(m.Rejected):m.recover_owned_root(args)
    self.assertEqual(real.exists(),mode!='owned');self.assertEqual(keep.read_text(),'preserve')
    if mode=='ambiguous':self.assertEqual((real/'outputs'/'foreign'/'keep').read_text(),'preserve');self.assertFalse((real/'test.key').exists())

 def test_checkout_cleanup_is_bounded_and_preserves_external_indeterminate_ledger(self):
  workflow=self.workflow();step=next(x for x in workflow['jobs']['image']['steps'] if x.get('name')=='Remove owned checkout workspace')
  self.assertIn('always()',step['if']);self.assertIn("steps.checkout.outcome == 'success'",step['if']);script=step['with']['script']
  harness=r'''
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),actual=require('node:child_process');
const base=fs.realpathSync(process.env.FIXTURE_ROOT),parent=path.join(base,'swiftregistry-io'),workspace=path.join(parent,'swiftregistry-io'),temp=path.join(base,'_temp');
fs.mkdirSync(workspace,{recursive:true});fs.mkdirSync(temp);fs.mkdirSync(path.join(workspace,'.git'));fs.writeFileSync(path.join(workspace,'source'),'owned');
const state=path.join(parent,'.helm-image-proof-state');fs.mkdirSync(state,{mode:0o700});const ledger=path.join(state,'indeterminate-ledger.json');fs.writeFileSync(ledger,'preserve');fs.symlinkSync(temp,path.join(workspace,'external-link'));
process.env.RUNNER_WORKSPACE=parent;process.env.RUNNER_TEMP=temp;process.env.GITHUB_WORKSPACE=workspace;
if(process.env.MODE==='symlink'){process.env.GITHUB_WORKSPACE=path.join(parent,'linked');fs.symlinkSync(workspace,process.env.GITHUB_WORKSPACE);}
if(process.env.MODE==='foreign')process.env.RUNNER_WORKSPACE=base;
let calls=0;const child={execFileSync(cmd,args,opts){calls++;assert.equal(cmd,'python3');assert.equal(opts.timeout,60000);assert.equal(opts.killSignal,'SIGKILL');return actual.execFileSync(process.env.FIXTURE_PYTHON,args,opts);}};
(async()=>{let error;try{await new (Object.getPrototypeOf(async function(){}).constructor)('require','context','core',SCRIPT)(name=>name==='node:child_process'?child:require(name),{repo:{repo:'swiftregistry-io'}},{info(){}})}catch(e){error=e}
assert.equal(Boolean(error),process.env.MODE!=='owned');assert.equal(calls,process.env.MODE==='owned'?1:0);assert.equal(fs.readFileSync(ledger,'utf8'),'preserve');if(process.env.MODE==='owned')assert.deepEqual(fs.readdirSync(workspace),[]);else assert.ok(fs.existsSync(path.join(workspace,'source')));})().catch(e=>{console.error(e);process.exitCode=1});
'''.replace('SCRIPT',json.dumps(script))
  for mode in ['owned','symlink','foreign']:
   with self.subTest(mode=mode),tempfile.TemporaryDirectory() as directory:
    result=subprocess.run([os.environ.get('CI_NODE_BINARY','node'),'-e',harness],env=dict(os.environ,FIXTURE_ROOT=directory,FIXTURE_PYTHON=sys.executable,MODE=mode),capture_output=True,timeout=10)
    self.assertEqual(result.returncode,0,result.stderr)

class RecoveryChecks(unittest.TestCase):
 def test_delayed_create_after_empty_views_is_observed_before_state_removed(self):
  self.exercise('delayed')
 def test_never_registered_preserves_state_and_ledger_as_indeterminate(self):
  self.exercise('never')
 def test_foreign_container_is_never_removed(self):
  self.exercise('foreign')
 def test_confirmed_container_is_queried_by_original_cid(self):
  self.exercise('known')
 def exercise(self,mode):
  run='a'*32;name='buildx_buildkit_helm450-'+run+'0';volume=name+'_state';own='b'*64;foreign='c'*64
  proof={'run':run,'builder':'helm450-'+run,'builder_container_name':name,'state_volume':volume,'engine_id':'engine','buildkit_image_id':'driver','preserved_existing_container_ids':[foreign],
         'creation':{'builder':{'attempted':True,'confirmed':True},'container':{'attempted':True,'confirmed':False},'volume':{'attempted':True,'confirmed':True}}}
  data={'Id':foreign if mode=='foreign' else own,'Name':'/'+name,'Image':'driver','Config':{'Image':m.BUILDKIT,'Labels':{m.OWNER_LABEL:run}},'Mounts':[{'Type':'volume','Name':volume,'Destination':'/var/lib/buildkit'}]}
  clock=[0.];queries=[0];references=[];exists=[mode=='known'];state=[True];removed=[];snapshots=[]
  if mode=='known':proof['builder_container_id']=own;proof['creation']['container']['confirmed']=True
  def docker(*args,**kwargs):
   if args[0]=='info':return types.SimpleNamespace(returncode=0,stdout='engine',stderr='')
   if args[:2]==('container','inspect'):
    queries[0]+=1;references.append(args[-1])
    if mode in {'delayed','foreign'} and queries[0]==3:exists[0]=True
    return types.SimpleNamespace(returncode=0 if exists[0] else 1,stdout=json.dumps([data]) if exists[0] else '',stderr='' if exists[0] else 'No such container')
   if args[:2]==('volume','inspect'):return types.SimpleNamespace(returncode=0 if state[0] else 1,stdout=json.dumps([{'Name':volume,'Labels':{m.OWNER_LABEL:run}}]) if state[0] else '',stderr='' if state[0] else 'No such volume')
   if args[0]=='rm':
    self.assertNotEqual(mode,'foreign');self.assertTrue(proof['creation']['container']['confirmed']);removed.append(args[-1]);exists[0]=False
   elif args[0]=='ps':return types.SimpleNamespace(returncode=0,stdout=own if exists[0] else '',stderr='')
   elif args[:2]==('volume','rm'):
    self.assertFalse(exists[0]);self.assertTrue(proof['creation']['container']['confirmed']);removed.append(volume);state[0]=False
   else:raise AssertionError('unexpected recovery command')
   return types.SimpleNamespace(returncode=0,stdout='',stderr='')
  def pause(seconds):clock[0]+=seconds
  with mock.patch.object(m.time,'monotonic',side_effect=lambda:clock[0]),mock.patch.object(m.time,'sleep',side_effect=pause):
   if mode in {'delayed','known'}:m.recover_builder(proof,docker,lambda:snapshots.append(copy.deepcopy(proof)))
   else:
    with self.assertRaises(m.Rejected):m.recover_builder(proof,docker,lambda:snapshots.append(copy.deepcopy(proof)))
  if mode in {'delayed','known'}:
   if mode=='known':self.assertEqual(references[:2],[own,name])
   self.assertEqual(removed,[own,volume]);self.assertTrue(proof['cleanup_complete']);self.assertFalse(state[0])
  else:
   self.assertTrue(state[0]);self.assertEqual(removed,[]);self.assertFalse(proof.get('cleanup_complete',False))
   if mode=='never':self.assertTrue(proof['cleanup_indeterminate']);self.assertEqual(clock[0],30)
  self.assertTrue(queries[0]>=3)

 def test_always_recovery_keeps_indeterminate_ledger_and_state_but_removes_key(self):
  run='a'*32;name='buildx_buildkit_helm450-'+run+'0';clock=[0.];mutations=[]
  proof={'run':run,'source_sha':'a'*40,'builder':'helm450-'+run,'builder_container_name':name,'state_volume':name+'_state','engine_id':'engine','buildkit_image_id':'driver','preserved_existing_container_ids':[],'cleanup_complete':False,
         'creation':{'builder':{'attempted':True,'confirmed':True},'container':{'attempted':True,'confirmed':False},'volume':{'attempted':True,'confirmed':True}}}
  with tempfile.TemporaryDirectory() as temp:
   base,recovery_env=recovery_layout(temp);root=base/'helm-image-proof-12-1-owned';root.mkdir(mode=0o700);(root/'outputs').mkdir();inner=root/'outputs'/('helm450-image-'+run);inner.mkdir(mode=0o700)
   (root/'owner.json').write_text(json.dumps({'repository':'object-so/swiftregistry-io','run':'12','attempt':'1','source':'a'*40,'dockerHost':'unix:///fixture.sock','engine':'engine'}));(root/'test.key').write_text('synthetic-only')
   (root/'owner.json').chmod(0o600)
   m.durable_receipt(inner,proof)
   shutil.rmtree(recovery_env['RUNNER_TEMP']) # Runner automatic temp cleanup must not erase the recovery ledger.
   self.assertTrue((inner/'ledger.json').exists())
   def docker(stage,*args,**kw):
    if args[0]=='info':return types.SimpleNamespace(returncode=0,stdout='engine',stderr='')
    if args[:2]==('container','inspect'):return types.SimpleNamespace(returncode=1,stdout='',stderr='No such container')
    mutations.append(args);raise AssertionError('Unconfirmed create must not delete state')
   def pause(seconds):clock[0]+=seconds
   with mock.patch.dict(os.environ,recovery_env,clear=True),mock.patch.object(m.Stage,'docker',docker),mock.patch.object(m.time,'monotonic',side_effect=lambda:clock[0]),mock.patch.object(m.time,'sleep',side_effect=pause):
    with self.assertRaises(m.Rejected):m.recover_owned_root(['--root',str(root),'--source-sha','a'*40,'--workflow-run','12','--workflow-attempt','1'])
   self.assertFalse((root/'test.key').exists());self.assertTrue((inner/'ledger.json').exists());self.assertTrue(root.exists());self.assertEqual(mutations,[])
   retained=json.loads((inner/'ledger.json').read_text());self.assertTrue(retained['cleanup_indeterminate']);self.assertFalse(retained['cleanup_complete'])

if __name__=='__main__':
 unittest.main()
