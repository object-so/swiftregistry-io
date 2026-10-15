import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import time
import unittest


ROOT = Path(__file__).resolve().parents[2]
FAKE_DOCKER = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
a = sys.argv[1:]
root = Path(os.environ['FIXTURE_STATE'])
with (root / 'calls').open('a') as f:
    f.write(json.dumps(a) + '\n')
lock = root / 'lock'
mode = os.environ.get('FIXTURE_MODE', '')
def operation_barrier(marker):
    # Register the FIFO reader before readiness; the gate forces this ordering in tests.
    with os.fdopen(os.open(root / 'release', os.O_RDWR)) as reader:
        print(marker, flush=True)
        with (root / 'ready-gate').open() as gate: gate.readline()
        reader.readline()
if a[0] == 'ps':
    if '--format' in a: print('fixture-image')
    else:
        for service in ['postgres', 'minio', 'api']:
            if any(x.endswith('.service=' + service) for x in a): print(service)
elif a[0] == 'inspect':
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
    print('owned-lock-id')
elif a[0] == 'run':
    (root / 'copy').touch()
    if mode == 'copy-block':
        operation_barrier('BACKUP_COPY_RUNNING')
    sys.exit(1 if mode == 'copy-fail' else 0)
elif a[0] == 'rm':
    if mode == 'rm-fail': sys.exit(1)
    assert a[-1] == 'owned-lock-id'
    assert lock.read_text() == 'owned-lock-id'
    lock.unlink()
elif a[0] == 'exec':
    command = ' '.join(a)
    if 'pg_isready' in command or '/minio/health/ready' in command: pass
    elif 'pg_dump' in command:
        if mode == 'dump-fail': sys.exit(1)
        print('fixture dump')
    elif 'pg_restore' in command:
        sys.stdin.read()
        print('TABLE DATA')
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
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.state = Path(self.temp.name)
        binary = self.state / 'docker'
        binary.write_text(FAKE_DOCKER)
        binary.chmod(0o700)
        config = self.state / 'backup.env'
        config.write_text('BACKUP_S3_BUCKET=fixture\nBACKUP_S3_ENDPOINT=https://fixture.invalid\n'
                          'BACKUP_ACCESS_KEY_ID=fixture\nBACKUP_SECRET_ACCESS_KEY=fixture\n')
        config.chmod(0o600)
        self.env = dict(os.environ, PATH=str(self.state) + os.pathsep + str(Path(sys.executable).parent) + os.pathsep + os.defpath,
                        FIXTURE_STATE=str(self.state), BACKUP_ENV_FILE=str(config),
                        BACKUP_COMPOSE_PROJECT='fixture', BACKUP_MC_IMAGE='fixture-image', BACKUP_WAIT_SECONDS='0')

    def run_script(self, name, *arguments, mode=''):
        return subprocess.run(['bash', str(ROOT / 'scripts' / name), *arguments],
                              env=dict(self.env, FIXTURE_MODE=mode), capture_output=True, text=True, timeout=10)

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

    def test_gc_success_releases_lock(self):
        result = self.run_script('gc-artifacts-prod.sh', '--minimum-age-hours', '0.5', '--writers-fenced')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((self.state / 'gc').exists())
        self.assertFalse((self.state / 'lock').exists())
        calls = [json.loads(line) for line in (self.state / 'calls').read_text().splitlines()]
        run = next(call for call in calls if call[0] == 'run')
        self.assertEqual(run[run.index('--name') + 1], 'fixture-backup-lock')
        removals = [call for call in calls if call[0] == 'rm']
        self.assertEqual(len(removals), 1)
        self.assertIn('-v', removals[0])
        self.assertEqual(removals[0][-1], 'owned-lock-id')
        self.assertEqual(run[run.index('--pull') + 1], 'never')
        self.assertEqual(run[run.index('--network') + 1], 'none')
        self.assertTrue(any(call[:4] == ['exec', 'api', '/app/RegistryWorker', 'gc'] for call in calls))
        self.assertTrue(any(call[:6] == ['exec', 'api', '/usr/bin/timeout', '--kill-after=1s', '5s', '/app/RegistryWorker'] for call in calls))

    def test_gc_failure_retains_lock_and_blocks_backup(self):
        result = self.run_script('gc-artifacts-prod.sh', '--minimum-age-hours', '24', '--writers-fenced', mode='gc-fail')
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.state / 'lock').exists())
        backup = self.run_script('backup-prod.sh')
        self.assertNotEqual(backup.returncode, 0)
        self.assertFalse((self.state / 'copy').exists())
        self.assertEqual((self.state / 'lock').read_text(), 'owned-lock-id')

    def test_invalid_gc_inputs_never_access_docker(self):
        for arguments in [[], ['--minimum-age-hours', '24'], ['--writers-fenced'],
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
        self.assert_signal_retains_lock('gc-artifacts-prod.sh',
                                        ['--minimum-age-hours', '24', '--writers-fenced'], 'gc-block', 'GC_RUNNING')

    def test_backup_signal_retains_lock(self):
        self.assert_signal_retains_lock('backup-prod.sh', [], 'copy-block', 'BACKUP_COPY_RUNNING')


if __name__ == '__main__':
    unittest.main()
