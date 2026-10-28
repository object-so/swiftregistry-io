"""Execute the real restore shell against synthetic Docker/storage boundaries."""
import contextlib
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
DOCKER = r'''#!/usr/bin/env python3
import hashlib,json,os,stat,sys,time
from pathlib import Path
a=sys.argv[1:]; root=Path(os.environ['FIXTURE_STATE']); p=root/'state.json'
s=json.loads(p.read_text()); s['calls'].append(a)
def finish(code=0, output=''):
 p.write_text(json.dumps(s)); print(output,end=''); sys.exit(code)
mode=set(os.environ.get('FAILURE','').split('+')); nonempty=os.environ.get('NONEMPTY')=='1'
keys={'acme/tool/1.0.0/source-archive.zip':b'archive-one', 'tests/target/2.0.0/source-archive.zip':b'archive-two'}
if a[:2]==['image','inspect']: finish(output='PGDATA=/unsupported\n' if os.environ.get('BAD_PGDATA')=='1' else 'PGDATA=/var/lib/postgresql/data\n')
if a[:2]==['network','create']: s['networks'].append('owned-network'); finish(output='owned-network\n')
if a[:2]==['network','rm']:
 if 'network' in mode: finish(1)
 s['networks'].remove(a[-1]); finish()
if a[:2]==['network','ls']:
 ident=next(x[3:] for x in a if x.startswith('id=')); finish(output=ident if ident in s['networks'] else '')
if a[0]=='run':
 if '--env-file' in a: s.setdefault('env_file_modes',[]).append(stat.S_IMODE(Path(a[a.index('--env-file')+1]).stat().st_mode))
 role='pg' if 'fixture-pg' in a else ('minio' if 'fixture-minio' in a else 'mc')
 ident='owned-'+role; s['containers'].append(ident); s['volumes'].append(ident+'-volume'); finish(output=ident+'\n')
if a[0]=='rm':
 if 'container' in mode and a[-1]=='owned-minio': finish(1)
 if not ('residue' in mode and a[-1]=='owned-minio'):
  s['containers'].remove(a[-1])
  if not ('volume' in mode and a[-1]=='owned-minio'): s['volumes'].remove(a[-1]+'-volume')
 finish()
if a[0]=='inspect': finish(output=a[-1]+'-volume\n')
if a[:2]==['volume','ls']:
 name=next(x[5:] for x in a if x.startswith('name=')); finish(output=name if name in s['volumes'] else '')
if a[0]=='ps':
 if 'query' in mode: finish(2)
 matches=[x[3:] for x in a if x.startswith('id=')]
 if matches: finish(output=matches[0] if matches[0] in s['containers'] else '')
 finish()
if a[0]!='exec': finish(2)
if 'pg_restore' in a:
 sys.stdin.buffer.read()
 if 'restore' in mode: finish(42)
 if 'signal' in mode:
  p.write_text(json.dumps(s)); (root/'restoring').touch(); time.sleep(30)
 finish()
if 'psql' in a:
 q=a[a.index('-c')+1]
 if 'select tablename' in q: finish(output=('artifacts' if nonempty else 'users')+'\n')
 if 'pg_tables' in q: finish(output='1\n' if nonempty else '0\n')
 if 'select storage_key' in q:
  separator=a[a.index('-F')+1]
  finish(output=''.join(separator.join([k,hashlib.sha256(v).hexdigest(),str(len(v))])+'\n' for k,v in keys.items()))
 finish(output='2\n' if nonempty else '1\n')
script=a[-1]; key=next((x[2:] for x in a if x.startswith('K=')),None)
if 'last-success.json' in script: finish(output=json.dumps({'dump':'db/fixture.dump','finished':'20261028T000000Z','dump_bytes':4},separators=(',',':'))+'\n')
if 'DUMP_KEY' in script: finish(output='dump')
if 'mc ls --recursive' in script: finish(output='object1\nobject2\n' if nonempty else '')
if key is not None:
 if key not in keys: finish(1)
 if 'mc cat' in script: finish(output=keys[key].decode())
finish()
'''


class RestoreDrillLifecycleTests(unittest.TestCase):
    @contextlib.contextmanager
    def fixture(self, failure='', nonempty=False, memory_storage='0', bad_pgdata=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'scratch').mkdir()
            (root / 'docker').write_text(DOCKER)
            (root / 'docker').chmod(0o700)
            state = root / 'state.json'
            state.write_text(json.dumps({'containers': ['foreign-container'], 'networks': ['foreign-network'], 'volumes': ['foreign-volume'], 'calls': []}))
            config = root / 'backup.env'
            config.write_text('BACKUP_S3_BUCKET=fixture\nBACKUP_S3_ENDPOINT=http://fixture.invalid\n'
                              'BACKUP_ACCESS_KEY_ID=fixture\nBACKUP_SECRET_ACCESS_KEY=fixture\n')
            config.chmod(0o600)
            env = dict(os.environ, PATH=str(root) + os.pathsep + str(Path(sys.executable).parent) + os.pathsep + os.defpath,
                       FIXTURE_STATE=str(root), TMPDIR=str(root / 'scratch'), BACKUP_ENV_FILE=str(config),
                       DRILL_PG_IMAGE='fixture-pg', DRILL_MINIO_IMAGE='fixture-minio', BACKUP_MC_IMAGE='fixture-mc',
                       FAILURE=failure, NONEMPTY='1' if nonempty else '0', DRILL_MEMORY_STORAGE=memory_storage,
                       BAD_PGDATA='1' if bad_pgdata else '0')
            yield root, state, env

    def execute(self, env):
        return subprocess.run(['bash', str(ROOT / 'scripts/restore-drill.sh')], env=env,
                              capture_output=True, text=True, timeout=10)

    def test_cleanup_failure_or_residue_never_returns_success(self):
        for failure in ['container', 'network', 'residue', 'query', 'volume']:
            with self.subTest(failure=failure), self.fixture(failure) as (root, state, env):
                result = self.execute(env)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('정리 실패', result.stderr)
                self.assertEqual(list((root / 'scratch').iterdir()), [])
                calls = json.loads(state.read_text())['calls']
                self.assertFalse(any('foreign-container' in c or 'foreign-network' in c for c in calls))

    def test_success_reclaims_only_owned_resources_and_hides_temporary_credentials(self):
        with self.fixture() as (root, state, env):
            result = self.execute(env)
            self.assertEqual(result.returncode, 0, result.stderr)
            data = json.loads(state.read_text())
            self.assertEqual(data['containers'], ['foreign-container'])
            self.assertEqual(data['networks'], ['foreign-network'])
            self.assertEqual(data['volumes'], ['foreign-volume'])
            self.assertEqual(data['env_file_modes'], [0o600, 0o600])
            self.assertEqual(list((root / 'scratch').iterdir()), [])
            starts = [c for c in data['calls'] if c[0] == 'run']
            self.assertTrue(all('--cpus' in c and '--memory' in c for c in starts))
            self.assertFalse(any(x.startswith(('MINIO_ROOT_PASSWORD=', 'MINIO_ROOT_USER=', 'TMP_KEY=', 'TMP_SECRET='))
                                 for c in data['calls'] for x in c))

    def test_nonempty_artifact_rows_use_actual_tabs_and_check_both_payloads(self):
        with self.fixture(nonempty=True) as (_, state, env):
            result = self.execute(env)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('내용 대조 2 개 중 불일치 0', result.stdout)
            calls = json.loads(state.read_text())['calls']
            exports = [c for c in calls if '-F' in c]
            self.assertEqual(exports[0][exports[0].index('-F') + 1], '\t')
            reads = [x for c in calls if c[0] == 'exec' and 'mc cat' in c[-1] for x in c if x.startswith('K=')]
            self.assertEqual(len(reads), 2)

    def test_restore_failure_is_preserved_after_cleanup(self):
        for failure in ['restore', 'restore+container']:
            with self.subTest(failure=failure), self.fixture(failure) as (_, state, env):
                result = self.execute(env)
                self.assertEqual(result.returncode, 1)
                self.assertIn('pg_restore 실패', result.stderr)
                if failure == 'restore':
                    self.assertEqual(json.loads(state.read_text())['containers'], ['foreign-container'])
                else:
                    self.assertIn('정리 실패', result.stderr)

    def test_explicit_ram_storage_uses_bounded_mounts_and_checks_complete_artifacts(self):
        with self.fixture(nonempty=True, memory_storage='1') as (_, state, env):
            result = self.execute(env)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('내용 대조 2 개 중 불일치 0', result.stdout)
            starts = [c for c in json.loads(state.read_text())['calls'] if c[0] == 'run']
            pg = next(c for c in starts if 'fixture-pg' in c)
            store = next(c for c in starts if 'fixture-minio' in c)
            self.assertIn('--tmpfs=/var/lib/postgresql/data:rw,nosuid,noexec,size=512m', pg)
            self.assertIn('--tmpfs=/data:rw,nosuid,noexec,size=512m', store)
            self.assertTrue(all(c[c.index('--log-driver') + 1] == 'none' for c in starts))

    def test_invalid_storage_mode_stops_before_docker(self):
        with self.fixture(memory_storage='true') as (_, state, env):
            result = self.execute(env)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(json.loads(state.read_text())['calls'], [])

    def test_ram_storage_rejects_an_incompatible_pgdata_before_creation(self):
        with self.fixture(memory_storage='1', bad_pgdata=True) as (_, state, env):
            result = self.execute(env)
            self.assertNotEqual(result.returncode, 0)
            calls = json.loads(state.read_text())['calls']
            self.assertFalse(any(c[0] == 'run' or c[:2] == ['network', 'create'] for c in calls))

    def test_term_reclaims_resources_and_returns_signal_failure(self):
        with self.fixture('signal') as (root, state, env):
            process = subprocess.Popen(['bash', str(ROOT / 'scripts/restore-drill.sh')], env=env,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
            try:
                deadline = time.monotonic() + 5
                while not (root / 'restoring').exists() and time.monotonic() < deadline:
                    time.sleep(0.02)
                self.assertTrue((root / 'restoring').exists())
                os.killpg(process.pid, signal.SIGTERM)
                process.communicate(timeout=10)
                self.assertEqual(process.returncode, 143)
                self.assertEqual(json.loads(state.read_text())['containers'], ['foreign-container'])
                self.assertEqual(list((root / 'scratch').iterdir()), [])
            finally:
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.communicate()
