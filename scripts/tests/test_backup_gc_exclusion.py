import json
import importlib.util
import os
import re
from pathlib import Path
import select
import signal
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[2]
FAKE_DOCKER = r'''#!/usr/bin/env python3
import json, os, sys, subprocess, shlex, time
from pathlib import Path
a = sys.argv[1:]
if a[:1] == ['--host']: a=a[2:]
root = Path(__file__).resolve().parent
with (root / 'calls').open('a') as f:
    f.write(json.dumps(sys.argv[1:]) + '\n')
lock = root / 'lock'
mode = (root/'mode').read_text() if (root/'mode').exists() else ''
def operation_barrier(marker):
    # Register the FIFO reader before readiness; the gate forces this ordering in tests.
    with os.fdopen(os.open(root / 'release', os.O_RDWR)) as reader:
        print(marker, flush=True)
        with (root / 'ready-gate').open() as gate: gate.readline()
        reader.readline()
containers = root / 'containers.json'
def load(): return json.loads(containers.read_text()) if containers.exists() else {}
def save(data): containers.write_text(json.dumps(data))
def record(cid, name, image, running):
    data=load(); data[cid]={'Id':cid,'Name':'/'+name,'Image':image,'Config':{'Image':image,'Labels':{'io.swiftregistry.gc-owner':a[a.index('--label')+1].split('=',1)[1]}},'State':{'Running':running,'ExitCode':0,'OOMKilled':False},'Mounts':[]};save(data)
image='sha256:'+'a'*64
if a[0] == 'context':
    name=a[-1] if a[-1]!='{{.Endpoints.docker.Host}}' else (root/'current-context').read_text() if (root/'current-context').exists() else 'default'
    print({'default':'unix:///fixture/docker.sock','current':'unix:///fixture/current.sock','named':'unix:///fixture/named.sock','remote':'tcp://fixture.invalid:2375'}[name])
elif a[0] == 'info': print('fixture-engine')
elif a[0] == 'image': print(json.dumps([{'Id':image,'Config':{'Volumes':None}}]))
elif a[0] == 'create':
    assert '--env-file' in a
    envfile=Path(a[a.index('--env-file')+1]);assert envfile.stat().st_mode & 0o777 == 0o600
    (root/'collector-env').write_text(envfile.read_text())
    (root/'envfile-path').write_text(str(envfile))
    record('collector-id',a[a.index('--name')+1],image,False)
    data=load();data['collector-id']['Config']['Env']=envfile.read_text().splitlines();save(data)
    (root/'collector-inspect.json').write_text(json.dumps(data['collector-id']))
    if mode=='delayed-create':
        data=load();(root/'pending-create.json').write_text(json.dumps({'collector-id':data.pop('collector-id')}));save(data);sys.exit(1)
    if mode=='lost-create': sys.exit(1)
    print('collector-id')
elif a[0] == 'start':
    data=load();data['collector-id']['State']['Running']=True;save(data)
    print('collector-id')
elif a[0] == 'ps':
    late_lock=root/'pending-lock.json'
    if late_lock.exists():
        marker=root/'lock-polls';count=int(marker.read_text())+1 if marker.exists() else 1;marker.write_text(str(count))
        if count>=2:
            data=load();data.update(json.loads(late_lock.read_text()));save(data);late_lock.unlink()
    pending=root/'pending-create.json'
    if pending.exists():
        counter=root/'pending-polls';count=int(counter.read_text())+1 if counter.exists() else 1;counter.write_text(str(count))
        if count>=3:
            data=load();data.update(json.loads(pending.read_text()));save(data);pending.unlink()
    if any('io.swiftregistry.gc-owner=' in x for x in a) or any(x.startswith('id=') for x in a):
        data=load()
        for cid,d in data.items():
            if any(x.startswith('id=') and x[3:]!=cid for x in a): continue
            names=[x for x in a if x.startswith('name=')]
            if names and names[0][7:-1] != d['Name']: continue
            print(cid)
    elif '--format' in a: print('fixture-image')
    else:
        for service in ['postgres', 'minio', 'api']:
            if any(x.endswith('.service=' + service) for x in a): print(service)
elif a[0] == 'inspect':
    if '--format' not in a:
        if a[-1]=='api':
            print(json.dumps([{'Id':'api','Image':image,'State':{'Running':True,'StartedAt':(time.strftime('%Y-%m-%dT%H:%M:%S',time.gmtime(int((root/'api-start').read_text())//1000000000))+'.'+str(int((root/'api-start').read_text())%1000000000).zfill(9)+'Z') if mode.startswith('api-file') else '1970-01-01T00:00:02.000000000Z'},'Config':{'User':'65532:65532','Env':['DATABASE_URL_FILE=/run/secrets/db',('S3_ACCESS_KEY_ID_FILE=/run/secrets/api-access' if mode.startswith('api-file') else 'S3_ACCESS_KEY_ID=api-only'),'S3_ENDPOINT=http://minio:9000','S3_BUCKET_ARTIFACTS=fixture-bucket','TOKEN_HASH_PEPPER=must-not-copy','REDIS_URL=must-not-copy']},'Mounts':[{'Type':'bind','Source':str(root/'db'),'Destination':'/run/secrets/db','RW':False}]+([{'Type':'bind','Source':str(root/'api-access'),'Destination':'/run/secrets/api-access','RW':False}] if mode.startswith('api-file') else [])}]))
        else: print(json.dumps([load()[a[-1]]]))
    else:
        fmt = a[a.index('--format') + 1]
        if '.Mounts' in fmt: print('/fixture/secret')
        elif '.NetworkSettings.Networks' in fmt: print('fixture-network')
        elif '.Config.Env' in fmt: print('S3_BUCKET_ARTIFACTS=fixture-bucket')
        elif '.Image' in fmt: print('fixture-image')
        else: sys.exit('unexpected inspect')
elif a[0] == 'run' and '--name' in a:
    try:
        with lock.open('x') as f: f.write('owned-lock-id')
    except FileExistsError: sys.exit(125)
    if '--label' in a: record('owned-lock-id',a[a.index('--name')+1],image,True)
    if mode=='delayed-lock':
        data=load();(root/'pending-lock.json').write_text(json.dumps({'owned-lock-id':data.pop('owned-lock-id')}));save(data);sys.exit(1)
    if mode=='lost-lock-response': sys.exit(1)
    print('owned-lock-id')
elif a[0] == 'run':
    (root / 'copy').touch()
    if mode == 'copy-block':
        operation_barrier('BACKUP_COPY_RUNNING')
    sys.exit(1 if mode == 'copy-fail' else 0)
elif a[0] == 'rm':
    if a[-1]=='collector-id':
        if mode == 'collector-rm-fail': sys.exit(1)
        data=load();data.pop('collector-id',None);save(data);sys.exit(0)
    if mode == 'rm-fail': sys.exit(1)
    assert a[-1] == 'owned-lock-id'
    assert lock.read_text() == 'owned-lock-id'
    lock.unlink()
    data=load();data.pop('owned-lock-id',None);save(data)
elif a[0] == 'exec':
    command = ' '.join(a)
    if '-i' in a and 'collector-id' in a:
        incoming=sys.stdin.read()
        if mode=='seed-fail': sys.exit(1)
        script=a[-1].replace('/tmp/gc-credentials',shlex.quote(str(root/'seeded')))
        subprocess.run(['/bin/sh','-ec',script],input=incoming,text=True,check=True)
    elif 'pg_isready' in command or '/minio/health/ready' in command: pass
    elif 'pg_dump' in command:
        if mode == 'dump-fail': sys.exit(1)
        print('fixture dump')
    elif 'pg_restore' in command:
        sys.stdin.read()
        print('TABLE DATA')
    elif '/usr/bin/stat' in a and a[-1]=='/run/secrets/api-access':
        target=root/('api-original' if mode=='api-file-rebind' else 'api-access')
        st=target.stat();seconds,nanos=divmod(st.st_mtime_ns,1000000000)
        print(str(st.st_dev)+':'+str(st.st_ino)+':'+str(seconds)+':'+time.strftime('%Y-%m-%d %H:%M:%S',time.gmtime(seconds))+'.'+str(nanos).zfill(9)+' +0000')
    elif '/usr/bin/stat' in a:
        inode='21' if mode=='atomic-bind-replace' and 'collector-id' in a else '20'
        modified='2:1970-01-01 00:00:02.000000001 +0000' if mode=='inplace-edit' else '1:1970-01-01 00:00:01.000000001 +0000'
        print('10:'+inode+':'+modified)
    elif '/usr/bin/id' in a: print('0' if mode=='root-user' else '65532')
    elif '--help' in a:
        if mode == 'old-image': sys.exit(64)
    elif '/app/RegistryWorker' in a:
        (root / 'gc').touch()
        if mode == 'gc-block':
            operation_barrier('GC_RUNNING')
        sys.exit(1 if mode == 'gc-fail' else 0)
    else: sys.exit('unexpected exec')
else: sys.exit('unexpected docker command')
'''


class BackupGCExclusionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir=Path(tempfile.gettempdir()).resolve())
        self.addCleanup(self.temp.cleanup)
        self.state = Path(self.temp.name)
        binary = self.state / 'docker'
        binary.write_text(FAKE_DOCKER)
        binary.chmod(0o700)
        config = self.state / 'backup.env'
        config.write_text('BACKUP_S3_BUCKET=fixture\nBACKUP_S3_ENDPOINT=https://fixture.invalid\n'
                          'BACKUP_ACCESS_KEY_ID=fixture\nBACKUP_SECRET_ACCESS_KEY=fixture\n')
        config.chmod(0o600)
        for name,value in [('gc-access','gc-only'),('gc-secret','fixture \" \\ secret'),('db','db-private')]:
            target=self.state/name;target.write_text(value);target.chmod(0o600)
        (self.state/'api-access').write_bytes(b'api-only\r\n');(self.state/'api-access').chmod(0o444)
        (self.state/'api-start').write_text(str(time.time_ns()))
        self.env = dict(os.environ, GC_ACCESS_KEY_ID_FILE=str(self.state/'gc-access'),GC_SECRET_ACCESS_KEY_FILE=str(self.state/'gc-secret'), PATH=str(self.state) + os.pathsep + str(Path(sys.executable).parent) + os.pathsep + os.defpath,
                        FIXTURE_STATE=str(self.state), BACKUP_ENV_FILE=str(config),
                        BACKUP_COMPOSE_PROJECT='fixture', BACKUP_MC_IMAGE='fixture-image', BACKUP_WAIT_SECONDS='0')
        for key in ['DOCKER_CONTEXT','DOCKER_HOST','DOCKER_CONFIG']:self.env.pop(key,None)

    def run_script(self, name, *arguments, mode=''):
        (self.state/'mode').write_text(mode)
        return subprocess.run(['bash', str(ROOT / 'scripts' / name), *arguments],
                              env=dict(self.env, FIXTURE_MODE=mode), capture_output=True, text=True, timeout=10)

    def assert_gc_correlation(self, output, owned=True):
        runs=re.findall(r'^GC run=([0-9a-f]{32})$',output,re.M)
        self.assertEqual(len(runs),1,output)
        receipts=re.findall(r'^GC owned_lock=([^ ]+) run=([0-9a-f]{32})$',output,re.M)
        if owned:
            self.assertEqual(receipts,[('owned-lock-id',runs[0])],output)
        else:
            self.assertEqual(receipts,[],output)
        for name in ['gc-access','gc-secret']:
            self.assertNotIn((self.state/name).read_text(),output)
        return runs[0]

    def test_lost_lock_response_reports_only_verified_owned_identity(self):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='lost-lock-response')
        self.assertNotEqual(result.returncode,0)
        output=result.stdout+result.stderr
        run=self.assert_gc_correlation(output)
        self.assertIn('retaining lock owned-lock-id run='+run,output)
        self.assertTrue((self.state/'lock').exists())
        self.assertFalse((self.state/'gc').exists())

    def test_docker_target_selection_matches_operator_precedence(self):
        cases=[({},None,'unix:///fixture/docker.sock'),
               ({},'current','unix:///fixture/current.sock'),
               ({'DOCKER_HOST':'unix:///fixture/explicit.sock'},'current','unix:///fixture/explicit.sock'),
               ({'DOCKER_CONTEXT':'named','DOCKER_HOST':'tcp://ignored.invalid:2375'},'current','unix:///fixture/named.sock')]
        for overrides,current,expected in cases:
            with self.subTest(overrides=overrides,current=current):
                if (self.state/'seeded').exists():shutil.rmtree(self.state/'seeded')
                if (self.state/'calls').exists():(self.state/'calls').unlink()
                if current:(self.state/'current-context').write_text(current)
                elif (self.state/'current-context').exists():(self.state/'current-context').unlink()
                original=self.env.copy();self.env.update(overrides)
                try:
                    result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced')
                finally:self.env=original
                self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                calls=[json.loads(line) for line in (self.state/'calls').read_text().splitlines()]
                for call in calls:
                    if call[0]=='context':continue
                    self.assertEqual(call[:2],['--host',expected])
                context_calls=[call for call in calls if call[0]=='context']
                if 'DOCKER_CONTEXT' in overrides:self.assertEqual(context_calls[0][-1],'named')
                elif 'DOCKER_HOST' in overrides:self.assertEqual(context_calls,[])

    def test_explicit_remote_docker_target_never_falls_back_or_mutates(self):
        for overrides in [{'DOCKER_HOST':'tcp://fixture.invalid:2375'}, {'DOCKER_CONTEXT':'remote','DOCKER_HOST':'unix:///fixture/ignored.sock'}]:
            with self.subTest(overrides=overrides):
                if (self.state/'calls').exists():(self.state/'calls').unlink()
                original=self.env.copy();self.env.update(overrides)
                try:result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced')
                finally:self.env=original
                self.assertNotEqual(result.returncode,0)
                calls=[json.loads(line) for line in (self.state/'calls').read_text().splitlines()] if (self.state/'calls').exists() else []
                self.assertTrue(all(call[0]=='context' for call in calls))
                self.assertFalse((self.state/'lock').exists())

    def test_gc_credentials_are_required_before_docker(self):
        self.env.pop('GC_ACCESS_KEY_ID_FILE')
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced')
        self.assertNotEqual(result.returncode,0)
        self.assertFalse((self.state/'calls').exists())

    def test_gc_rejects_unsafe_secret_inputs_before_docker(self):
        target=self.state/'gc-secret'
        for data in ['', 'x\n', 'x\r', 'x\0', 'x'*2049]:
            with self.subTest(data_length=len(data)):
                target.write_text(data)
                result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced')
                self.assertNotEqual(result.returncode,0)
                self.assertFalse((self.state/'calls').exists())
        target.write_text('safe');target.chmod(0o644)
        self.assertNotEqual(self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced').returncode,0)
        target.chmod(0o600);link=self.state/'link';link.symlink_to(target)
        self.env['GC_SECRET_ACCESS_KEY_FILE']=str(link)
        self.assertNotEqual(self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced').returncode,0)
        self.assertFalse((self.state/'calls').exists())

    def test_gc_rejects_api_identity_and_root_before_lock(self):
        (self.state/'gc-access').write_text('api-only')
        self.assertNotEqual(self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced').returncode,0)
        self.assertFalse((self.state/'lock').exists())
        (self.state/'gc-access').write_text('gc-only')
        self.assertNotEqual(self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='root-user').returncode,0)
        self.assertFalse((self.state/'lock').exists())

    def test_collector_cleanup_failure_retains_lock_and_erases_envfile(self):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='collector-rm-fail')
        self.assertNotEqual(result.returncode,0)
        self.assertTrue((self.state/'lock').exists())
        self.assertFalse(Path((self.state/'envfile-path').read_text()).exists())
        self.assertIn('collector-id',json.loads((self.state/'containers.json').read_text()))

    def test_lost_collector_create_response_is_reclaimed_but_lock_retained(self):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='lost-create')
        self.assertNotEqual(result.returncode,0)
        self.assertTrue((self.state/'lock').exists())
        self.assertNotIn('collector-id',json.loads((self.state/'containers.json').read_text()))
        self.assertFalse(Path((self.state/'envfile-path').read_text()).exists())

    def test_exec_cli_timeout_does_not_claim_success_even_if_worker_finished(self):
        spec=importlib.util.spec_from_file_location('isolated_gc',ROOT/'scripts/gc-artifacts-prod.py')
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        actual_run=subprocess.run
        def timed_run(command, **kwargs):
            result=actual_run(command,**kwargs)
            if '/app/RegistryWorker' in command and 'gc' in command and '--help' not in command:
                self.assertGreater(kwargs['timeout'],0)
                self.assertLessEqual(kwargs['timeout'],1800)
                raise subprocess.TimeoutExpired(command,kwargs['timeout'])
            return result
        previous={sig:signal.getsignal(sig) for sig in (signal.SIGTERM,signal.SIGHUP,signal.SIGINT)}
        try:
            with mock.patch.dict(os.environ,self.env,clear=True), mock.patch.object(sys,'argv',['gc','--minimum-age-hours','24','--writers-fenced']), mock.patch.object(module.subprocess,'run',side_effect=timed_run):
                with self.assertRaises(subprocess.TimeoutExpired):module.main()
        finally:
            for sig,handler in previous.items():signal.signal(sig,handler)
        self.assertTrue((self.state/'lock').exists())
        self.assertNotIn('collector-id',json.loads((self.state/'containers.json').read_text()))
        self.assertFalse(Path((self.state/'envfile-path').read_text()).exists())

    def test_failed_secret_seeding_never_invokes_gc_and_retains_lock(self):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='seed-fail')
        self.assertNotEqual(result.returncode,0)
        self.assertFalse((self.state/'gc').exists())
        self.assertTrue((self.state/'lock').exists())
        data=json.loads((self.state/'containers.json').read_text())
        self.assertNotIn('collector-id',data)
        self.assertFalse(Path((self.state/'envfile-path').read_text()).exists())

    def assert_db_change_rejected(self, mode):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode=mode)
        self.assertNotEqual(result.returncode,0,result.stdout+result.stderr)
        self.assertFalse((self.state/'gc').exists())
        self.assertTrue((self.state/'lock').exists())
        self.assertNotIn('collector-id',json.loads((self.state/'containers.json').read_text()))

    def test_db_atomic_replace_never_runs_gc(self):
        self.assert_db_change_rejected('atomic-bind-replace')

    def test_db_poststartup_inplace_edit_never_runs_gc(self):
        self.assert_db_change_rejected('inplace-edit')

    def test_delayed_create_registration_is_reconciled_before_cleanup_claim(self):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='delayed-create')
        self.assertNotEqual(result.returncode,0)
        # A post-query completes the delayed daemon registration if cleanup missed it.
        subprocess.run([str(self.state/'docker'),'ps','-a','-q'],env=self.env,capture_output=True,check=True)
        self.assertFalse((self.state/'pending-create.json').exists())
        self.assertNotIn('collector-id',json.loads((self.state/'containers.json').read_text()))
        self.assertTrue((self.state/'lock').exists())

    def test_unknown_create_never_registered_is_indeterminate_not_clean_absence(self):
        spec=importlib.util.spec_from_file_location('gc_unknown',ROOT/'scripts/gc-artifacts-prod.py')
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        instance=module.Collector('24')
        instance.collector_attempted=True
        instance.lock='known-lock';instance.lock_verified=True
        clock=[0.0];sleeps=[];calls=[]
        def pause(seconds):sleeps.append(seconds);clock[0]+=seconds
        def docker(*args,**kwargs):
            calls.append(args)
            return subprocess.CompletedProcess(args,0,stdout='',stderr='')
        instance.docker=docker;instance.same_engine=lambda:None
        previous={sig:signal.getsignal(sig) for sig in (signal.SIGTERM,signal.SIGHUP,signal.SIGINT)}
        try:
            with mock.patch.object(module.time,'monotonic',side_effect=lambda:clock[0]),mock.patch.object(module.time,'sleep',side_effect=pause):
                with self.assertRaisesRegex(module.Failure,'collector cleanup indeterminate run='+instance.token+' name='+instance.name):instance.cleanup()
        finally:
            for sig,handler in previous.items():signal.signal(sig,handler)
        self.assertEqual(sum(sleeps),30)
        self.assertFalse(any(call[0]=='rm' for call in calls))
        self.assertFalse(instance.completed)

    def test_late_lock_acquisition_is_reported_indeterminate_and_preserved(self):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='delayed-lock')
        self.assertNotEqual(result.returncode,0)
        output=result.stdout+result.stderr
        run=self.assert_gc_correlation(output,owned=False)
        self.assertIn('lock acquisition indeterminate run='+run+' name=fixture-backup-lock',output)
        # Registration after the wrapper's observation remains a protected failed lock.
        subprocess.run([str(self.state/'docker'),'ps','-a','-q'],env=self.env,capture_output=True,check=True)
        self.assertIn('owned-lock-id',json.loads((self.state/'containers.json').read_text()))
        self.assertTrue((self.state/'lock').exists())
        self.assertFalse((self.state/'gc').exists())

    def test_api_file_atomic_replace_cannot_allow_actual_api_identity(self):
        key=self.state/'api-access'
        os.link(key,self.state/'api-original')
        replacement=self.state/'new-api';replacement.write_text('api-rotated');replacement.chmod(0o444)
        os.replace(replacement,key)
        (self.state/'gc-access').write_text('api-only')
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='api-file-rebind')
        self.assertNotEqual(result.returncode,0,result.stdout+result.stderr)
        self.assertFalse((self.state/'gc').exists())
        self.assertFalse((self.state/'lock').exists())

    def test_api_file_distinct_identity_preserves_crlf_file_contract(self):
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='api-file')
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
        self.assertTrue((self.state/'gc').exists())

    def test_api_file_poststartup_edit_rejected_before_lock(self):
        key=self.state/'api-access';key.chmod(0o600);key.write_text('api-rotated');key.chmod(0o444)
        modified=int((self.state/'api-start').read_text())+1
        os.utime(key,ns=(modified,modified))
        (self.state/'gc-access').write_text('api-only')
        result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='api-file')
        self.assertNotEqual(result.returncode,0,result.stdout+result.stderr)
        self.assertFalse((self.state/'gc').exists())
        self.assertFalse((self.state/'lock').exists())

    def test_api_file_read_is_bounded_and_rejects_embedded_controls(self):
        for data,reason in [(b'', 'empty or oversized'),(b'x'*2049,'empty or oversized'),(b'key\0bad','control bytes'),(b'key\nbad','control bytes')]:
            with self.subTest(size=len(data)):
                target=self.state/'api-access';target.chmod(0o600);target.write_bytes(data);target.chmod(0o444)
                result=self.run_script('gc-artifacts-prod.sh','--minimum-age-hours','24','--writers-fenced',mode='api-file')
                self.assertNotEqual(result.returncode,0)
                self.assertIn(reason,result.stderr)
                self.assertFalse((self.state/'lock').exists())
                self.assertFalse((self.state/'gc').exists())

    def test_failed_dump_retains_lock_and_never_starts_copy(self):
        result = self.run_script('backup-prod.sh', mode='dump-fail')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.state / 'copy').exists())
        self.assertTrue((self.state / 'lock').exists(), result.stdout + result.stderr)

    def test_failed_copy_retains_lock(self):
        result = self.run_script('backup-prod.sh', mode='copy-fail')
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.state / 'copy').exists())
        self.assertTrue((self.state / 'lock').exists(), result.stdout + result.stderr)

    def test_successful_backup_releases_owned_lock(self):
        result = self.run_script('backup-prod.sh')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((self.state / 'copy').exists())
        self.assertFalse((self.state / 'lock').exists())
        calls = [json.loads(line) for line in (self.state / 'calls').read_text().splitlines()]
        run = next(call for call in calls if call[0] == 'run' and '--name' in call)
        self.assertEqual(run[run.index('--name') + 1], 'fixture-backup-lock')
        removals = [call for call in calls if call[0] == 'rm']
        self.assertEqual(len(removals), 1)
        self.assertIn('-v', removals[0])
        self.assertEqual(removals[0][-1], 'owned-lock-id')
        probes = [call for call in calls if any('pg_isready' in argument for argument in call)]
        self.assertTrue(probes)
        self.assertTrue(all(' -h 127.0.0.1' in ' '.join(call) for call in probes))

    def test_backup_cannot_start_under_gc_lock(self):
        (self.state / 'lock').write_text('other-gc-owner')
        result = self.run_script('backup-prod.sh')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.state / 'copy').exists())
        self.assertEqual((self.state / 'lock').read_text(), 'other-gc-owner')

    def test_gc_cannot_start_under_backup_lock(self):
        (self.state / 'lock').write_text('other-backup-owner')
        result = self.run_script('gc-artifacts-prod.sh', '--minimum-age-hours', '24', '--writers-fenced')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.state / 'gc').exists())
        self.assertEqual((self.state / 'lock').read_text(), 'other-backup-owner')
        self.assert_gc_correlation(result.stdout+result.stderr,owned=False)
        self.assertNotIn('other-backup-owner',result.stdout+result.stderr)

    def test_gc_success_releases_lock(self):
        result = self.run_script('gc-artifacts-prod.sh', '--minimum-age-hours', '0.5', '--writers-fenced')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((self.state / 'gc').exists())
        self.assertFalse((self.state / 'lock').exists())
        self.assert_gc_correlation(result.stdout+result.stderr)
        calls = [json.loads(line) for line in (self.state / 'calls').read_text().splitlines()]
        calls=[call[2:] if call[:1]==['--host'] else call for call in calls]
        run = next(call for call in calls if call[0] == 'run')
        self.assertEqual(run[run.index('--name') + 1], 'fixture-backup-lock')
        removals = [call for call in calls if call[0] == 'rm']
        self.assertEqual(len(removals), 2)
        self.assertIn('-v', removals[-1])
        self.assertEqual(removals[-1][-1], 'owned-lock-id')
        self.assertEqual(run[run.index('--pull') + 1], 'never')
        self.assertEqual(run[run.index('--network') + 1], 'none')
        self.assertFalse(any(call[:4] == ['exec', 'api', '/app/RegistryWorker', 'gc'] for call in calls))
        create=next(call for call in calls if call[0]=='create')
        self.assertEqual(create[create.index('--network')+1],'container:api')
        self.assertIn('--read-only',create)
        self.assertIn('ALL',create)
        self.assertNotIn('gc-only',json.dumps(calls))
        env=(self.state/'collector-env').read_text()
        self.assertNotIn('must-not-copy',env)
        metadata='\n'.join(json.loads((self.state/'collector-inspect.json').read_text())['Config']['Env'])
        self.assertNotIn('gc-only',metadata)
        self.assertNotIn((self.state/'gc-secret').read_text(),metadata)
        self.assertNotIn('gc-only',env)
        self.assertNotIn((self.state/'gc-secret').read_text(),env)
        self.assertIn('S3_ACCESS_KEY_ID_FILE=/tmp/gc-credentials/access-key',env)
        self.assertIn('S3_SECRET_ACCESS_KEY_FILE=/tmp/gc-credentials/secret-key',env)
        self.assertEqual((self.state/'seeded'/'access-key').read_bytes(),(self.state/'gc-access').read_bytes())
        self.assertEqual((self.state/'seeded'/'secret-key').read_bytes(),(self.state/'gc-secret').read_bytes())
        self.assertEqual((self.state/'seeded').stat().st_mode & 0o777,0o700)
        for name in ['access-key','secret-key']:self.assertEqual((self.state/'seeded'/name).stat().st_mode & 0o777,0o600)
        self.assertFalse(any((self.state/'gc-secret').read_text() in argument for call in calls for argument in call))
        self.assertFalse(Path((self.state/'envfile-path').read_text()).exists())
        self.assertTrue(any(call[:6] == ['exec', 'api', '/usr/bin/timeout', '--kill-after=1s', '5s', '/app/RegistryWorker'] for call in calls))

    def test_gc_failure_retains_lock_and_blocks_backup(self):
        result = self.run_script('gc-artifacts-prod.sh', '--minimum-age-hours', '24', '--writers-fenced', mode='gc-fail')
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.state / 'lock').exists())
        run=self.assert_gc_correlation(result.stdout+result.stderr)
        self.assertIn('retaining lock owned-lock-id run='+run,result.stdout+result.stderr)
        backup = self.run_script('backup-prod.sh')
        self.assertNotEqual(backup.returncode, 0)
        self.assertFalse((self.state / 'copy').exists())
        self.assertEqual((self.state / 'lock').read_text(), 'owned-lock-id')

    def test_invalid_gc_inputs_never_access_docker(self):
        for arguments in [[], ['--minimum-age-hours','24','--minimum-age-hours','48','--writers-fenced'], ['--minimum-age-hours=24','--writers-fenced'], ['--minimum-age','24','--writers-fenced'], ['--minimum-age-hours', '24'], ['--writers-fenced'],
                          ['--minimum-age-hours', '0', '--writers-fenced'],
                          ['--minimum-age-hours', 'nan', '--writers-fenced'],
                          ['--minimum-age-hours', '-1', '--writers-fenced'],
                          ['--minimum-age-hours', '1' + '0' * 400, '--writers-fenced']]:
            result = self.run_script('gc-artifacts-prod.sh', *arguments)
            self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.state / 'calls').exists())

    def test_missing_gc_binary_never_acquires_lock(self):
        result = self.run_script('gc-artifacts-prod.sh', '--minimum-age-hours', '24', '--writers-fenced', mode='old-image')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.state / 'lock').exists())
        self.assertFalse((self.state / 'gc').exists())

    def test_backup_lock_release_failure_is_reported(self):
        result = self.run_script('backup-prod.sh', mode='rm-fail')
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.state / 'copy').exists())
        self.assertTrue((self.state / 'lock').exists())
        self.assertIn('잠금 해제 실패', result.stdout + result.stderr)

    def test_gc_lock_release_failure_is_reported(self):
        result = self.run_script('gc-artifacts-prod.sh', '--minimum-age-hours', '24', '--writers-fenced', mode='rm-fail')
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.state / 'gc').exists())
        self.assertTrue((self.state / 'lock').exists())
        self.assertIn('lock release failed', result.stdout + result.stderr)

    def assert_signal_retains_lock(self, name, arguments, mode, marker):
        (self.state/'mode').write_text(mode)
        fifo = self.state / 'release'
        os.mkfifo(fifo)
        gate = self.state / 'ready-gate'
        os.mkfifo(gate)
        gate_fd = os.open(gate, os.O_RDWR)
        process = subprocess.Popen(['bash', str(ROOT / 'scripts' / name), *arguments],
                                   env=dict(self.env, FIXTURE_MODE=mode), stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, start_new_session=True, bufsize=0)
        try:
            deadline = time.monotonic() + 5
            while True:
                ready, _, _ = select.select([process.stdout], [], [], max(0, deadline - time.monotonic()))
                self.assertTrue(ready, 'Fixture did not reach the operation barrier')
                line = process.stdout.readline()
                self.assertTrue(line, 'Fixture exited before its operation barrier')
                if marker.encode() in line:
                    break
            process.terminate()
            self.assertTrue((self.state / 'lock').exists())
            fd = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)
            os.write(fd, b'finish\n')
            os.close(fd)
            os.write(gate_fd, b'finish\n')
            output, error = process.communicate(timeout=5)
            self.assertEqual(process.returncode, 143, output + error)
            self.assertTrue((self.state / 'lock').exists(), output + error)
        finally:
            os.write(gate_fd, b'finish\n')
            os.close(gate_fd)
            try:
                fd = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)
                try:
                    os.write(fd, b'finish\n')
                finally:
                    os.close(fd)
            except OSError:
                pass
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
            process.communicate(timeout=5)

    def test_gc_signal_retains_lock(self):
        (self.state/'mode').write_text('gc-block')
        os.mkfifo(self.state/'release');os.mkfifo(self.state/'ready-gate')
        process=subprocess.Popen(['bash',str(ROOT/'scripts/gc-artifacts-prod.sh'),'--minimum-age-hours','24','--writers-fenced'],env=dict(self.env,FIXTURE_MODE='gc-block'),stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True)
        try:
            ready,_,_=select.select([process.stdout],[],[],5)
            self.assertTrue(ready)
            self.assertIn(b'GC_RUNNING',process.stdout.readline())
            process.terminate();out,err=process.communicate(timeout=5)
            self.assertEqual(process.returncode,143,out+err)
            output=(out+err).decode()
            run=self.assert_gc_correlation(output)
            self.assertIn('retaining lock owned-lock-id run='+run,output)
            self.assertTrue((self.state/'lock').exists())
            self.assertNotIn('collector-id',json.loads((self.state/'containers.json').read_text()))
        finally:
            if process.poll() is None:os.killpg(process.pid,signal.SIGKILL)
            process.communicate(timeout=5)

    def test_backup_signal_retains_lock(self):
        self.assert_signal_retains_lock('backup-prod.sh', [], 'copy-block', 'BACKUP_COPY_RUNNING')


if __name__ == '__main__':
    unittest.main()
