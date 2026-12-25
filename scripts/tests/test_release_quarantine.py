"""Exercise the quarantine smoke's cleanup and signed-URL check without Docker or a server."""
import importlib.util
import json
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / 'scripts/test-release-quarantine.py'
DOCKER = r'''#!/usr/bin/env python3
import json,os,sys
from pathlib import Path
a=sys.argv[1:]; p=Path(os.environ['FIXTURE_STATE']); s=json.loads(p.read_text())
kind={'run':'container','ps':'container'}.get(a[0],a[0]); output=''
labels=[a[i+1] for i,x in enumerate(a) if x=='--label']
if a[0]=='run': s[kind][a[a.index('--name')+1]]=labels
elif a[1]=='create': s[kind][a[-1]]=labels
elif a[1]=='rm':
 if os.environ.get('KEEP')==kind: sys.exit(1)
 del s[kind][a[-1]]
else: output='\n'.join(n for n,v in s[kind].items() if a[-1].removeprefix('label=') in v)
p.write_text(json.dumps(s)); print(output)
'''
DRIVER = r'''
import argparse,importlib.util,signal,subprocess,sys,time
from pathlib import Path
spec=importlib.util.spec_from_file_location('smoke',sys.argv[1]); smoke=importlib.util.module_from_spec(spec); spec.loader.exec_module(smoke)
mode,binary,work=sys.argv[2:]
def start(fixture):
    labels=['--label',smoke.OWNER_LABEL+'=test','--label',smoke.RUN_LABEL+'='+fixture.run]
    smoke.docker('network','create',*labels,'owned-network')
    smoke.docker('volume','create',*labels,'owned-volume')
    smoke.docker('run','--name','owned-container',*labels,'image')
    fixture.database='database'; fixture.environment={'S3_BUCKET_ARTIFACTS':'bucket'}
    fixture.process=subprocess.Popen(['sleep','60'],start_new_session=True)
smoke.Fixture.start=start
def body(fixture):
    if mode=='failure': raise RuntimeError('injected failure')
    if mode=='cancel': print('ready',flush=True); time.sleep(30)
def cancelled(number,_): raise SystemExit(128+number)
signal.signal(signal.SIGTERM,cancelled)
smoke.execute(argparse.Namespace(server_binary=Path(binary),work_directory=Path(work),owner='test',postgres_image='p',redis_image='r'),body)
'''


def load():
    spec = importlib.util.spec_from_file_location('release_quarantine', SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class ReleaseQuarantineTests(unittest.TestCase):
    def execute(self, mode, keep=''):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, source in {'docker': DOCKER, 'swift': '#!/bin/sh\necho "Swift version 6.1"\n',
                                 'server': '#!/bin/sh\necho 0.0.0\n'}.items():
                (root / name).write_text(source)
                (root / name).chmod(0o755)
            (root / 'work').mkdir()
            foreign = {'foreign': ['swiftregistry.owner=test', 'swiftregistry.run=other']}
            state = root / 'state.json'
            state.write_text(json.dumps({kind: foreign for kind in ['container', 'volume', 'network']}))
            process = subprocess.Popen(
                [sys.executable, '-c', DRIVER, str(SCRIPT), mode, str(root / 'server'), str(root / 'work')],
                env={**os.environ, 'PATH': f"{root}:{os.environ['PATH']}", 'FIXTURE_STATE': str(state), 'KEEP': keep},
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            try:
                lines = []
                if mode == 'cancel':
                    for line in process.stdout:
                        lines.append(line)
                        if line == 'ready\n':
                            break
                    self.assertEqual(len(json.loads(state.read_text())['container']), 2)
                    process.send_signal(signal.SIGTERM)
                output = ''.join(lines) + process.communicate(timeout=30)[0]
            finally:
                process.kill()
                process.wait()
            server = next(json.loads(line)['serverPID'] for line in output.splitlines() if 'serverPID' in line)
            with self.assertRaises(ProcessLookupError, msg='The server process survived'):
                os.kill(server, 0)
            self.assertEqual(list((root / 'work').iterdir()), [], output)
            remaining = json.loads(state.read_text())
            for kind, names in remaining.items():
                self.assertEqual(names.pop('foreign'), foreign['foreign'], 'Another run lost its ' + kind)
            return process.returncode, remaining, output

    def test_every_exit_reclaims_only_this_run(self):
        for mode, expected in [('success', 0), ('failure', 1), ('cancel', 128 + signal.SIGTERM)]:
            with self.subTest(mode=mode):
                code, remaining, output = self.execute(mode)
                self.assertEqual(code, expected, output)
                self.assertEqual(remaining, {'container': {}, 'volume': {}, 'network': {}}, output)

    def test_a_resource_that_stays_fails_the_run(self):
        for kind in ['container', 'volume', 'network']:
            with self.subTest(kind=kind):
                code, remaining, output = self.execute('success', keep=kind)
                self.assertEqual(code, 1, output)
                self.assertIn('Owned resources remain', output)
                self.assertEqual({key: list(names) for key, names in remaining.items() if names}, {kind: ['owned-' + kind]})

    def test_signed_url_needs_its_signature_and_lifetime(self):
        # The presigned GET example of the AWS Signature Version 4 documentation.
        module, secret = load(), 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY'
        target = ('/test.txt?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1'
                  '%2Fs3%2Faws4_request&X-Amz-Date=20130524T000000Z&X-Amz-Expires=86400&X-Amz-SignedHeaders=host'
                  '&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404')
        issued = datetime(2013, 5, 24, tzinfo=timezone.utc)

        def status(url, seconds):
            return module.presigned_status(url, 'examplebucket.s3.amazonaws.com', 'AKIAIOSFODNN7EXAMPLE', secret,
                                           issued + timedelta(seconds=seconds))
        self.assertEqual(status(target, 86399), 200)
        self.assertEqual(status(target, 86400), 403)
        self.assertEqual(status(target.replace('Expires=86400', 'Expires=96400'), 0), 403)
        self.assertEqual(status(target.replace('/test.txt', '/other.txt'), 0), 403)
        self.assertEqual(status('/test.txt', 0), 403)


if __name__ == '__main__':
    unittest.main()
