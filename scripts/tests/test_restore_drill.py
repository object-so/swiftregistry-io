import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
DOCKER = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
a = sys.argv[1:]
root = Path(os.environ['FIXTURE_STATE'])
with (root / 'calls').open('a') as output: output.write(json.dumps(a) + '\n')
if a[:2] == ['network', 'create']: print('owned-network')
elif a[:2] in (['network', 'rm'], ['network', 'ls']): pass
elif a[0] in ('ps', 'inspect'): pass
elif a[0] == 'rm': pass
elif a[0] == 'run':
    if 'fixture-pg' in a: print('owned-pg')
    elif 'fixture-minio' in a: print('owned-minio')
    else: print('owned-mc')
elif a[0] == 'exec':
    if 'pg_isready' in a:
        marker = root / 'unix-probe'
        if '-h' in a and a[a.index('-h') + 1] == '127.0.0.1': sys.exit(0)
        # Official initialization accepts Unix connections, then stops that temporary server.
        if marker.exists(): sys.exit(1)
        marker.touch()
    elif 'mc ls tmp' in a[-1]:
        print('FIXTURE_AFTER_STABLE_POSTGRES', file=sys.stderr)
        sys.exit(77)
    else: pass
else: sys.exit('Unexpected Docker command')
'''


class RestoreDrillTests(unittest.TestCase):
    def test_readiness_does_not_accept_initialization_only_unix_server(self):
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory)
            binary = fixture / 'docker'
            binary.write_text(DOCKER)
            binary.chmod(0o700)
            config = fixture / 'backup.env'
            config.write_text('BACKUP_S3_BUCKET=fixture\nBACKUP_S3_ENDPOINT=http://fixture.invalid\n'
                              'BACKUP_ACCESS_KEY_ID=fixture\nBACKUP_SECRET_ACCESS_KEY=fixture\n')
            config.chmod(0o600)
            environment = dict(os.environ, PATH=str(fixture) + os.pathsep + str(Path(sys.executable).parent) + os.pathsep + os.defpath,
                               FIXTURE_STATE=str(fixture), BACKUP_ENV_FILE=str(config),
                               DRILL_PG_IMAGE='fixture-pg', DRILL_MINIO_IMAGE='fixture-minio', BACKUP_MC_IMAGE='fixture-mc')
            result = subprocess.run(['bash', str(ROOT / 'scripts/restore-drill.sh')], env=environment,
                                    capture_output=True, text=True, timeout=10)
            self.assertNotEqual(result.returncode, 0, 'The fixture intentionally stops before storage initialization')
            self.assertIn('FIXTURE_AFTER_STABLE_POSTGRES', result.stderr)
            calls = [json.loads(line) for line in (fixture / 'calls').read_text().splitlines()]
            removals = [call for call in calls if call[0] == 'rm']
            self.assertEqual({call[-1] for call in removals}, {'owned-pg', 'owned-minio', 'owned-mc'})
            self.assertTrue(all('-v' in call for call in removals))
            probes = [call for call in calls if 'pg_isready' in call]
            self.assertTrue(probes)
            self.assertTrue(all('-h' in call and call[call.index('-h') + 1] == '127.0.0.1' for call in probes))


if __name__ == '__main__':
    unittest.main()
