"""Fail-closed consumer detection, artifact extraction and fixture lifecycle."""
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import shlex
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from unittest.mock import patch

import yaml


ROOT = Path(__file__).resolve().parents[2]


class SignedTLSCITests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location('signed_tls_ci', ROOT / 'scripts/server-signed-tls.py')
        self.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.module)

    def test_oidc_build_paths_are_container_local_even_on_failure(self):
        self.addCleanup(os.umask, os.umask(0o077))
        repository = 'object-so/swiftregistry-io'
        environment = {name: value for name, value in self.module.SERVICES.items() if 'REDIS' not in name}
        environment.update(GITHUB_ACTIONS='true', GITHUB_JOB='trusted-oidc-fixture',
                           GITHUB_EVENT_NAME='workflow_dispatch', GITHUB_REPOSITORY=repository,
                           GITHUB_REF='refs/heads/feature/602-trusted-publisher-claims',
                           GITHUB_RUN_ID='451', GITHUB_RUN_ATTEMPT='2')
        original_exists = Path.exists
        fixture = None

        def fail_build(args, env, log, timeout):
            nonlocal fixture
            fixture = log.parent
            self.assertEqual(fixture.parent.resolve(), Path('/tmp').resolve())
            self.assertEqual(Path(env['HOME']).parent, fixture)
            self.assertEqual(Path(env['TMPDIR']), fixture)
            self.assertEqual(Path(args[args.index('--scratch-path') + 1]).parent, fixture)
            self.assertEqual(Path(args[args.index('--cache-path') + 1]).parent, fixture)
            self.assertEqual(json.loads((fixture / 'owner.json').read_text()),
                             {'repository': repository, 'run': '451', 'attempt': '2', 'job': 'trusted-oidc-fixture'})
            raise RuntimeError('fixture build failed')

        with tempfile.TemporaryDirectory() as runner_temp:
            environment['RUNNER_TEMP'] = runner_temp
            with (patch.dict(os.environ, environment, clear=True),
                  patch.object(self.module.platform, 'system', return_value='Linux'),
                  patch.object(self.module.platform, 'machine', return_value='x86_64'),
                  patch.object(Path, 'exists', lambda path: path == Path('/.dockerenv') or original_exists(path)),
                  patch.object(self.module, 'command', return_value='Swift version 6.1.3'),
                  patch.object(self.module, 'test_command', side_effect=fail_build)):
                with self.assertRaisesRegex(RuntimeError, 'fixture build failed'):
                    self.module.trusted_oidc_main()
            self.assertIsNotNone(fixture)
            self.assertFalse(fixture.exists())
            self.assertEqual(list(Path(runner_temp).iterdir()), [])

    def test_fixture_copies_only_explicit_disabled_host_profile(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / 'repository'
            fixture = Path(directory) / 'fixture'
            fixture.mkdir()
            profile = root / 'infra/caddy/hosts/disabled.caddy'
            profile.parent.mkdir(parents=True)
            with self.assertRaises(FileNotFoundError):
                self.module.copy_disabled_host_profile(fixture, root)
            profile.write_text('# explicitly disabled\n')
            self.module.copy_disabled_host_profile(fixture, root)
            self.assertEqual((fixture / 'hosts/disabled.caddy').read_bytes(), profile.read_bytes())
            self.assertEqual(list((fixture / 'hosts').iterdir()), [fixture / 'hosts/disabled.caddy'])

    def test_feature_and_test_must_arrive_together(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            store = root / 'server/Sources/RegistryAPI/Storage/S3ArtifactStore.swift'
            test = root / 'server/Tests/RegistryAPITests/S3SignedDownloadIntegrationTests.swift'
            store.parent.mkdir(parents=True)
            test.parent.mkdir(parents=True)
            store.write_text('struct S3ArtifactStore {}')
            self.assertFalse(self.module.consumer_required(root))
            store.write_text('func signedDownloadURL() {}')
            with self.assertRaises(RuntimeError): self.module.consumer_required(root)
            test.write_text('func testSignedDownloadAndExpiryWithTLS() {}')
            self.assertTrue(self.module.consumer_required(root))
            store.write_text('struct S3ArtifactStore {}')
            with self.assertRaises(RuntimeError): self.module.consumer_required(root)

    def test_empty_failed_or_skipped_results_are_not_success(self):
        good = ("Test Case 'S3SignedDownloadIntegrationTests.testSignedDownloadAndExpiryWithTLS' passed\n"
                "Executed 1 test, with 0 failures (0 unexpected)\n")
        self.module.validate_output(good, focused=True)
        for text in ['', 'Executed 0 tests, with 0 failures', good.replace('passed', 'skipped'),
                     good.replace('0 failures', '1 failures'), good + good,
                     good.replace('S3SignedDownloadIntegrationTests.', 'OtherTests.')]:
            with self.subTest(text=text):
                with self.assertRaises(RuntimeError): self.module.validate_output(text, focused=True)

    def test_full_suite_requires_both_frameworks_and_no_failures(self):
        good = 'Executed 622 tests, with 0 failures\n✔ Test run with 504 tests passed after 1 seconds.\n'
        self.module.validate_output(good, focused=False)
        for text in ['', good.replace('622', '0'), good.replace('504', '0'),
                     good.replace('0 failures', '1 failures')]:
            with self.assertRaises(RuntimeError): self.module.validate_output(text, focused=False)

    def test_full_suite_only_accepts_known_skips(self):
        good = 'Executed 622 tests, with 0 failures\n✔ Test run with 504 tests passed after 1 seconds.\n'
        known = ("Test Case 'SearchDBTests.testSearchPerformanceExplainAndP95' skipped (0.001 seconds)\n"
                 '✘ Test absentEntireBundleIsUnavailable() skipped.\n')
        self.module.validate_output(known + good, focused=False)
        for line in ["Test Case 'SearchDBTests.testSearch' skipped (0.001 seconds)\n",
                     '✘ Test missingDatabase() skipped.\n', '✘ Test missingDatabase() skipped: "No database"\n',
                     '✘ Suite DatabaseTests skipped.\n']:
            with self.subTest(line=line), self.assertRaisesRegex(RuntimeError, 'Unexpected skipped tests'):
                self.module.validate_output(known + line + good, focused=False)

    def test_workflow_services_carry_the_run_the_fixture_requires(self):
        values = {'github.run_id': '451', 'github.run_attempt': '2'}
        with patch.dict(os.environ, GITHUB_RUN_ID='451', GITHUB_RUN_ATTEMPT='2'):
            self.setUp()
        for workflow, name in [('ci', 'server'), ('minio-artifact', 'trusted-oidc-fixture')]:
            source = (ROOT / f'.github/workflows/{workflow}.yml').read_text()
            source = re.sub(r'\$\{\{ (github\.run_(?:id|attempt)) \}\}', lambda match: values[match.group(1)], source)
            job = yaml.safe_load(source)['jobs'][name]
            for key, value in self.module.SERVICES.items():
                if 'REDIS' not in key or name == 'server':
                    self.assertEqual(job['env'][key], value, name)
            self.assertEqual(job['services']['postgres']['env']['POSTGRES_DB'], 'swiftregistry_ci_451_2')
            self.assertEqual(job['env']['S3_BUCKET_ARTIFACTS'], 'swiftregistry-ci-451-2')
            for item in [job['container'], *job['services'].values()]:
                options = shlex.split(item['options'])
                labels = [value for flag, value in zip(options, options[1:]) if flag == '--label']
                self.assertEqual(labels, ['swiftregistry.owner=ci-' + name.removesuffix('-fixture'), 'swiftregistry.run=451-2'])

    def test_worker_template_is_dropped_when_full_test_command_fails(self):
        env = dict(self.module.SERVICES)
        directory = Path('/tmp/worker-template-fixture')
        with (patch.object(self.module, 'command') as command,
              patch.object(self.module, 'test_command', side_effect=RuntimeError('fixture tests failed')) as tests):
            with self.assertRaisesRegex(RuntimeError, '^fixture tests failed$'):
                self.module.run_full_suite(env, directory)

        create, migrate, drop = command.call_args_list
        name = create.args[0][-1]
        self.assertRegex(name, r'^swiftregistry_worker_template_[0-9a-f]{16}$')
        self.assertEqual(create.args[0][0], 'createdb')
        self.assertEqual(migrate.args[0][-3:], ['migrate', '--env', 'testing'])
        self.assertTrue(migrate.kwargs['env']['DATABASE_URL'].endswith('/' + name))
        self.assertEqual(tests.call_args.args[1]['SWIFTREGISTRY_WORKER_TEST_TEMPLATE'], name)
        self.assertEqual(tests.call_args.args[1]['DATABASE_URL'], env['DATABASE_URL'])
        self.assertEqual(tests.call_args.args[3], 3600)
        self.assertEqual(drop.args[0][0], 'dropdb')
        self.assertEqual(drop.args[0][-1], name)
        self.assertNotIn('SWIFTREGISTRY_WORKER_TEST_TEMPLATE', env)

    def test_worker_template_rejects_an_unowned_database_before_creating_anything(self):
        with patch.object(self.module, 'command') as command:
            with self.assertRaisesRegex(RuntimeError, 'owned integration database'):
                self.module.run_full_suite({'DATABASE_URL': 'postgres://elsewhere.invalid/db'}, Path('/tmp'))
        command.assert_not_called()

    def test_native_swiftpm_reclaims_its_dedicated_database_after_a_skip(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            roots = root / 'roots.pem'
            roots.write_text('system\n')
            (root / 'ca.crt').write_text('fixture\n')
            def skipped_test(*args):
                self.assertEqual(roots.read_text(), 'system\n\nfixture\n')
                return 'Executed 1 test, with 0 failures'

            with patch.object(self.module, 'SYSTEM_CA_BUNDLE', roots), patch.object(self.module, 'command') as command, \
                    patch.object(self.module, 'test_command', side_effect=skipped_test) as test:
                with self.assertRaisesRegex(RuntimeError, 'non-skipped'):
                    self.module.run_native_swiftpm({'RUN_REDIS_INTEGRATION_TESTS': '1'}, root)
            env = test.call_args.args[1]
            run_id = env['SWIFTPM_LIVE_RUN_ID']
            database = 'swiftregistry_test_swiftpm_live_' + run_id
            self.assertTrue(env['DATABASE_URL'].endswith('/' + database))
            self.assertEqual(env['S3_BUCKET_ARTIFACTS'], 'swiftpm-live-' + run_id)
            self.assertEqual(roots.read_text(), 'system\n')
            self.assertNotIn('RUN_REDIS_INTEGRATION_TESTS', env)
            self.assertEqual(command.call_args_list[0].args[0][0], 'createdb')
            self.assertEqual(command.call_args_list[-1].args[0][0], 'dropdb')
            self.assertEqual(command.call_args_list[-1].args[0][-1], database)

    def test_signed_native_swiftpm_uses_distinct_selector_and_signing_material(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            roots = root / 'roots.pem'
            roots.write_text('system')
            (root / 'ca.crt').write_text('tls-fixture')
            material = tuple(root / name for name in ('signing-ca.pem', 'signing-leaf.der', 'signing-key.der'))
            method = 'testRealSwiftPMPublishesSignedPrivatePackage'
            output = f"Test Case 'SwiftPMPublishLiveTests.{method}' passed\nExecuted 1 test, with 0 failures"
            with patch.object(self.module, 'SYSTEM_CA_BUNDLE', roots), \
                    patch.object(self.module, 'command') as command, \
                    patch.object(self.module, 'swiftpm_signing_certificates', return_value=material), \
                    patch.object(self.module, 'test_command', return_value=output) as test:
                self.module.run_native_swiftpm({}, root, signed=True)
            args, env, _, _ = test.call_args.args
            self.assertEqual(args[0], str(root / 'swift-build/debug/swiftregistryPackageTests.xctest'))
            self.assertEqual(args[-1], f'RegistryAPITests.SwiftPMPublishLiveTests/{method}')
            for name, path in zip(('CA', 'LEAF', 'KEY'), material):
                self.assertEqual(env[f'SWIFTPM_LIVE_SIGNING_{name}'], str(path))
            self.assertEqual(roots.read_text(), 'system')
            self.assertEqual(command.call_args_list[-1].args[0][0], 'dropdb')

    def test_focused_uses_exact_built_xctest_selector_without_swiftpm(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            binary = root / 'swift-build/debug/swiftregistryPackageTests.xctest'
            binary.parent.mkdir(parents=True)
            arguments = root / 'arguments.json'
            selector = 'RegistryAPITests.S3SignedDownloadIntegrationTests/testSignedDownloadAndExpiryWithTLS'
            binary.write_text('#!' + sys.executable + '\nimport json,sys\nfrom pathlib import Path\n'
                + 'Path(' + repr(str(arguments)) + ').write_text(json.dumps(sys.argv[1:]))\n'
                + 'if sys.argv[1:] == [' + repr(selector) + ']:\n'
                + ' print("Test Case \'S3SignedDownloadIntegrationTests.testSignedDownloadAndExpiryWithTLS\' passed")\n'
                + ' print("Executed 1 test, with 0 failures")\n'
                + 'else: print("Executed 0 tests, with 0 failures")\n')
            binary.chmod(0o700)
            tools = root / 'tools'; tools.mkdir()
            swift = tools / 'swift'; invoked = root / 'swift-invoked'
            swift.write_text('#!' + sys.executable + '\nfrom pathlib import Path\n'
                            + 'Path(' + repr(str(invoked)) + ').write_text("invoked")\nraise SystemExit(73)\n')
            swift.chmod(0o700)
            with patch('sys.stdout', new=io.StringIO()):
                self.module.run_focused_test({'PATH': str(tools)}, root / 'focused.log', root)
            self.assertFalse(invoked.exists(), 'Focused proof must not invoke SwiftPM/discovery again')
            self.assertEqual(json.loads(arguments.read_text()), [selector])
            binary.write_text('#!' + sys.executable + '\nprint("Executed 0 tests, with 0 failures")\n')
            with patch('sys.stdout', new=io.StringIO()):
                with self.assertRaises(RuntimeError):
                    self.module.run_focused_test({'PATH': str(tools)}, root / 'zero.log', root)

    def test_build_and_discovery_share_owned_scratch_instead_of_checkout(self):
        with tempfile.TemporaryDirectory() as directory:
            owner = Path(directory)
            expected = ['--package-path', 'server', '--scratch-path', str(owner / 'swift-build'), '--jobs', '2']
            self.assertEqual(self.module.swiftpm_args('build', owner, '--build-tests'),
                             ['swift', 'build', *expected, '--build-tests'])
            self.assertEqual(self.module.swiftpm_args('test', owner), ['swift', 'test', *expected])
            source = (ROOT / 'scripts/server-signed-tls.py').read_text()
            self.assertIn("test_command(swiftpm_args('build', directory", source)
            self.assertIn("test_command(swiftpm_args('test', directory", source)
            self.assertNotIn("server/.build", source)

    def test_missing_or_foreign_built_binary_never_falls_back_to_swift(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            build = root / 'swift-build/debug'; build.mkdir(parents=True)
            binary = build / 'swiftregistryPackageTests.xctest'
            with patch.object(self.module, 'test_command') as run:
                with self.assertRaises(RuntimeError):
                    self.module.run_focused_test({}, root / 'missing.log', root)
                run.assert_not_called()
            foreign = root / 'foreign'; foreign.write_text('binary'); foreign.chmod(0o700)
            binary.symlink_to(foreign)
            with patch.object(self.module, 'test_command') as run:
                with self.assertRaises(RuntimeError):
                    self.module.run_focused_test({}, root / 'foreign.log', root)
                run.assert_not_called()

    def archive(self, kind=tarfile.REGTYPE):
        stream = io.BytesIO()
        with tarfile.open(fileobj=stream, mode='w:gz') as archive:
            member = tarfile.TarInfo('caddy')
            member.type = kind
            member.linkname = '/outside'
            payload = b'binary'
            member.size = len(payload) if kind == tarfile.REGTYPE else 0
            archive.addfile(member, io.BytesIO(payload) if member.size else None)
        return stream.getvalue()

    def test_binary_is_checked_before_extracting_and_links_are_rejected(self):
        for kind in [tarfile.REGTYPE, tarfile.SYMTYPE, tarfile.LNKTYPE]:
            data = self.archive(kind)
            with patch.object(self.module, 'CADDY_SIZE', len(data)), patch.object(
                    self.module, 'CADDY_SHA256', hashlib.sha256(data).hexdigest()):
                if kind == tarfile.REGTYPE:
                    self.assertEqual(self.module.binary_bytes(data), b'binary')
                    with self.assertRaises(RuntimeError): self.module.binary_bytes(data + b'x')
                else:
                    with self.assertRaises(RuntimeError): self.module.binary_bytes(data)

    def test_projection_preserves_policy_and_quotes_paths(self):
        source = '# fixture\n{\n\temail fixture\n}\n'
        source += ''.join('{$' + name + '} {\n}\n' for name in self.module.HOSTS)
        cert, key = Path('/owned space/leaf.crt'), Path('/owned space/leaf.key')
        output = self.module.project(source, cert, key)
        self.assertIn('admin off', output)
        self.assertIn(json.dumps(str(cert)), output)
        tls = '\ttls ' + json.dumps(str(cert)) + ' ' + json.dumps(str(key)) + '\n'
        self.assertEqual(output.replace('\tauto_https off\n\tadmin off\n', '').replace(tls, ''), source)
        with self.assertRaises(RuntimeError): self.module.project('', cert, key)

    def test_owned_child_is_stopped_and_reaped(self):
        child = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(30)'],
                                 start_new_session=True)
        try:
            self.module.stop(child)
            self.assertIsNotNone(child.returncode)
        finally:
            if child.poll() is None: child.kill()
            child.wait(timeout=5)

    def test_canceled_command_stops_its_compiler_before_workspace_cleanup(self):
        driver = """
import importlib.util, signal, sys
from pathlib import Path
source, destination, child = sys.argv[1:]
spec = importlib.util.spec_from_file_location('fixture', source)
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)
def cancelled(number, frame):
    raise SystemExit(128 + number)
signal.signal(signal.SIGTERM, cancelled)
fixture.test_command([sys.executable, '-c', child, destination], {}, Path(destination) / 'build.log', 30)
"""
        child = """
import signal, sys, time
from pathlib import Path
root = Path(sys.argv[1])
def stopped(number, frame):
    (root / 'stopped').touch()
    raise SystemExit(0)
signal.signal(signal.SIGTERM, stopped)
(root / 'ready').touch()
time.sleep(30)
"""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            wrapper = subprocess.Popen([sys.executable, '-c', driver, str(ROOT / 'scripts/server-signed-tls.py'),
                                        directory, child], stdout=subprocess.DEVNULL)
            try:
                until = time.monotonic() + 5
                while not (root / 'ready').exists() and time.monotonic() < until:
                    time.sleep(0.02)
                self.assertTrue((root / 'ready').exists())
                wrapper.terminate()
                self.assertEqual(wrapper.wait(timeout=8), 128 + signal.SIGTERM)
                self.assertTrue((root / 'stopped').exists())
            finally:
                if wrapper.poll() is None:
                    wrapper.kill()
                wrapper.wait(timeout=5)

    def test_cleanup_stops_writers_after_group_leader_exits(self):
        writer = """
import signal, sys, time
from pathlib import Path
signal.signal(signal.SIGTERM, signal.SIG_IGN)
release, halt, ended, output = map(Path, sys.argv[1:])
output.write_bytes(b'writer ready')
while not release.exists() and not halt.exists():
    time.sleep(0.01)
while not halt.exists():
    with output.open('ab') as artifact:
        artifact.write(b'x')
    time.sleep(0.02)
ended.touch()
"""
        launcher = """
import subprocess, sys, time
from pathlib import Path
kind, writer, release, halt, ended, output = sys.argv[1:]
subprocess.Popen([sys.executable, '-c', writer, release, halt, ended, output])
while not Path(output).is_file():
    time.sleep(0.01)
if kind == 'running':
    time.sleep(30)
"""
        for kind in ('exited', 'running'):
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                workspace = root / 'workspace'
                output = workspace / 'server/.build/artifact'
                output.parent.mkdir(parents=True)
                release, halt, ended = (root / name for name in ('run-writer', 'halt-writer', 'writer-ended'))
                leader = subprocess.Popen([sys.executable, '-c', launcher, kind, writer,
                                           str(release), str(halt), str(ended), str(output)],
                                          start_new_session=True)
                writer_stopped = False
                try:
                    deadline = time.monotonic() + 5
                    while not output.is_file() and time.monotonic() < deadline:
                        time.sleep(0.01)
                    self.assertTrue(output.is_file())
                    if kind == 'exited':
                        while not os.waitid(os.P_PID, leader.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT):
                            self.assertLess(time.monotonic(), deadline)
                            time.sleep(0.01)
                    original = output.read_bytes()
                    self.module.stop(leader)
                    release.touch()
                    time.sleep(0.2)
                    self.assertEqual(output.read_bytes(), original, 'Compiler wrote after group cleanup')
                    writer_stopped = True
                    subprocess.run(['bash', str(ROOT / 'scripts/ci-cleanup-workspace.sh')],
                                   env=dict(os.environ, GITHUB_WORKSPACE=str(workspace),
                                            GITHUB_ACTIONS='true', CI_CHECKOUT_OWNED='true'), check=True)
                    self.assertEqual(list(workspace.iterdir()), [])
                    subprocess.run(['git', 'init', '--quiet', str(workspace)], check=True)
                    subprocess.run(['git', '-C', str(workspace), 'checkout', '--quiet', '--orphan', 'next'],
                                   check=True)
                finally:
                    if not writer_stopped:
                        halt.touch()
                        deadline = time.monotonic() + 1
                        while not ended.exists() and time.monotonic() < deadline:
                            time.sleep(0.01)
                    if leader.returncode is None:
                        self.module.stop(leader)

    def test_test_child_gets_fixture_configuration_without_platform_credentials(self):
        values = dict(self.module.SERVICES, PATH='/fixture/bin', GITHUB_ACTIONS='true', GITHUB_TOKEN='fixture-platform-token',
                      ACTIONS_RUNTIME_TOKEN='fixture-runtime-token', SSH_AUTH_SOCK='/foreign/socket',
                      DOCKER_AUTH_CONFIG='foreign-config', MINIO_PUBLISH_TOKEN='fixture-writer-token')
        with patch.dict(os.environ, values, clear=True):
            env = self.module.test_environment('https://localhost:9443', Path('/owned/ca.crt'))
        self.assertEqual(env['RUN_S3_SIGNED_URL_INTEGRATION_TESTS'], '1')
        self.assertEqual(env['GITHUB_ACTIONS'], 'true')
        self.assertEqual(env['SIGNED_URL_S3_ENDPOINT'], 'https://localhost:9443')
        self.assertNotIn('S3_DOWNLOAD_ENDPOINT', env)
        self.assertEqual(env['S3_BUCKET_ARTIFACTS'], values['S3_BUCKET_ARTIFACTS'])
        self.assertEqual(env['SIGNED_URL_S3_INTERNAL_ENDPOINT'], 'http://minio:9000')
        self.assertEqual(env['SIGNED_URL_CA_FILE'], '/owned/ca.crt')
        for key in ['GITHUB_TOKEN', 'ACTIONS_RUNTIME_TOKEN', 'SSH_AUTH_SOCK',
                    'DOCKER_AUTH_CONFIG', 'MINIO_PUBLISH_TOKEN']:
            self.assertNotIn(key, env)

    def test_output_is_streamed_and_zero_exit_does_not_invent_results(self):
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / 'output.log'
            with patch('sys.stdout', new=io.StringIO()) as output:
                text = self.module.test_command([sys.executable, '-c', 'print("진행")'],
                                                {}, log, 5)
            self.assertEqual(text, '진행\n')
            self.assertEqual(output.getvalue(), text)
            with self.assertRaises(RuntimeError): self.module.validate_output(text, focused=True)

    def test_completed_roots_are_reclaimed_but_active_or_unverified_ones_are_preserved(self):
        import yaml
        workflow = yaml.load((ROOT / '.github/workflows/ci.yml').read_text(), Loader=yaml.BaseLoader)
        script = next(s['with']['script'] for s in workflow['jobs']['server']['steps']
                      if s.get('name') == 'Expose bundled Node for the HTTPS fixture')
        harness = r'''
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const temp=process.env.RUNNER_TEMP, mode=process.env.FIXTURE_CASE, repo='object-so/swiftregistry-io';
function make(run,owner=repo) {
 const dir=path.join(temp,'sr-signed-tls-'+run+'-1-fixture');
 fs.mkdirSync(dir);fs.writeFileSync(path.join(dir,'owner.json'),JSON.stringify({repository:owner,run:String(run),attempt:'1',job:'server'}));
 fs.writeFileSync(path.join(dir,'full-tests.log'),'fixture evidence');return dir;
}
const done=make(42),live=make(43),foreign=make(44,'foreign/repo');
const blocked=mode==='unclean'?make(45):mode==='current'?make(99):null;
const context={repo:{owner:'object-so',repo:'swiftregistry-io'}}, evidence=[],exports=[];
const api={async getWorkflowRunAttempt({run_id,attempt_number}){return {data:{id:run_id,run_attempt:attempt_number,status:run_id===43?'in_progress':'completed'}};},
 listJobsForWorkflowRunAttempt(){}};
const github={rest:{actions:api},async paginate(method,{run_id}){assert.equal(method,api.listJobsForWorkflowRunAttempt);return [{name:'server',status:'completed',steps:[{name:'Stop containers',conclusion:run_id===45?'failure':'success'}]}];}};
const core={summary:{addCodeBlock(data){evidence.push(JSON.parse(data));return this;},async write(){}},exportVariable(k,v){exports.push([k,v]);}};
(async()=>{
 let error;
 try {await new (Object.getPrototypeOf(async function(){}).constructor)('require','github','context','core',process.env.SCRIPT)(require,github,context,core);}
 catch(e){error=e;}
 if(mode==='normal'){assert(!error);assert(!fs.existsSync(done));assert.equal(exports[0][0],'CI_NODE_BINARY');assert.equal(evidence[0].logs[0].bytes,16);}
 else {assert(error);assert(fs.existsSync(blocked));}
 assert(fs.existsSync(live));assert(fs.existsSync(foreign));
})().catch(e=>{console.error(e);process.exit(1)});
'''
        for case in ['normal', 'unclean', 'current']:
            with self.subTest(case=case), tempfile.TemporaryDirectory() as directory:
                env = dict(os.environ, RUNNER_TEMP=directory, GITHUB_RUN_ID='99', GITHUB_RUN_ATTEMPT='1',
                           GITHUB_REPOSITORY='object-so/swiftregistry-io', SCRIPT=script, FIXTURE_CASE=case)
                result = subprocess.run([os.environ.get('CI_NODE_BINARY', 'node'), '-e', harness],
                                        env=env, capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, 0, result.stderr)
