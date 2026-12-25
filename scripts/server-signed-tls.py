#!/usr/bin/env python3
"""Run the unchanged server suite with an owned HTTPS artifact fixture."""
import codecs
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import selectors
import signal
import socket
import ssl
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
import uuid


ROOT = Path(__file__).resolve().parents[1]
# v2.11.4 Linux amd64 asset API avoids the failing browser download gateway (#237).
CADDY_URL = 'https://api.github.com/repos/caddyserver/caddy/releases/assets/436912315'
CADDY_SIZE = 17238873
CADDY_SHA256 = '527fbf917c39189a1e3b31d34fa955601680b2d5c8055d2a87b8b9588dec7bb9'
SYSTEM_CA_BUNDLE = Path('/etc/ssl/certs/ca-certificates.crt')
HOSTS = ['PUBLIC_HOST', 'APP_HOST', 'ARTIFACT_HOST', 'REGISTRY_HOST', 'REDIRECT_HOSTS']
METHOD = 'S3SignedDownloadIntegrationTests.testSignedDownloadAndExpiryWithTLS'
SIGNED_BUCKET = 'signed-download-fixture'
# The workflow names the disposable database and bucket after the same run and attempt.
RUN, ATTEMPT = os.environ.get('GITHUB_RUN_ID', '0'), os.environ.get('GITHUB_RUN_ATTEMPT', '0')
SERVICES = {'RUN_S3_INTEGRATION_TESTS': '1', 'S3_ENDPOINT': 'http://minio:9000',
            'S3_ACCESS_KEY_ID': 'minioadmin', 'S3_SECRET_ACCESS_KEY': 'minioadmin',
            'S3_BUCKET_ARTIFACTS': f'swiftregistry-ci-{RUN}-{ATTEMPT}',
            'RUN_DB_INTEGRATION_TESTS': '1',
            'DATABASE_URL': f'postgres://swiftregistry:swiftregistry@postgres:5432/swiftregistry_ci_{RUN}_{ATTEMPT}',
            'RUN_REDIS_INTEGRATION_TESTS': '1', 'REDIS_TEST_URL': 'redis://redis:6379'}


# These need fixtures the full suite does not provide. Any other skip means a service or flag went missing.
EXPECTED_SKIPS = {
    'AccountActionTokenDBTests.testMailpitReceivesPersistedActionLinksThatHTTPConsumesOnlyOnce',
    'CandidateSupplyChainOfflineLiveTests.testActualOfflineOSVResultsBlockVulnerableAndPermitCleanCandidate',
    'HostMigrationBrowserFixtureTests.testHostMigrationBrowserPhase',
    'RecoveryBrowserFixtureTests.testLiveRecoveryConfirmationWithBrowser',
    'SMTPMailSenderTests.testTLSMailpitIntegration',
    'SearchDBTests.testSearchPerformanceExplainAndP95',
    'SwiftPMPublishLiveTests.testRealGitHubOIDCExchangePublishesThroughNativeSwiftPM',
    'SwiftPMPublishLiveTests.testRealSwiftPMPublishesPrivatePackage',
    'SwiftPMPublishLiveTests.testRealSwiftPMPublishesSignedPrivatePackage',
    'SwiftPMPublishLiveTests.testRealSwiftPMRechecksSupplyChainPolicyAfterBaseline',
    'absentEntireBundleIsUnavailable()',
}


def test_environment(endpoint, ca):
    allowed = ['PATH', 'HOME', 'LANG', 'LC_ALL', 'TMPDIR', 'CI', 'GITHUB_ACTIONS', 'LD_LIBRARY_PATH', *SERVICES.keys()]
    result = {key: os.environ[key] for key in allowed if key in os.environ}
    result.update(RUN_S3_SIGNED_URL_INTEGRATION_TESTS='1', SIGNED_URL_S3_ENDPOINT=endpoint,
                  SIGNED_URL_S3_INTERNAL_ENDPOINT='http://minio:9000', SIGNED_URL_CA_FILE=str(ca),
                  GIT_TERMINAL_PROMPT='0')
    return result


def consumer_required(root):
    source = (root / 'server/Sources/RegistryAPI/Storage/S3ArtifactStore.swift').read_text()
    test = root / 'server/Tests/RegistryAPITests/S3SignedDownloadIntegrationTests.swift'
    feature = bool(re.search(r'\bfunc\s+signedDownloadURL\s*\(', source))
    if feature != test.is_file():
        raise RuntimeError('Signed-download implementation and required test must arrive together')
    if feature and not re.search(r'\bfunc\s+testSignedDownloadAndExpiryWithTLS\s*\(', test.read_text()):
        raise RuntimeError('Required signed-download test method is missing')
    return feature


def validate_output(text, focused):
    text = re.sub(r'\x1b\[[0-9;]*m', '', text)
    totals = re.findall(r'Executed (\d+) tests?, with (\d+) failures?', text)
    if not totals or any(int(failed) for _, failed in totals):
        raise RuntimeError('XCTest execution or success evidence is missing')
    if focused:
        passed = re.findall(
            r"^Test Case 'S3SignedDownloadIntegrationTests\.testSignedDownloadAndExpiryWithTLS' passed",
            text, re.M)
        if (len(passed) != 1 or any(int(count) != 1 for count, _ in totals)
                or re.search(r"Test Case '[^']+' skipped", text)):
            raise RuntimeError('Exactly one executed, non-skipped signed TLS test is required')
    else:
        swift = re.findall(r'Test run with (\d+) tests(?: in \d+ suites)? passed', text)
        if max(int(count) for count, _ in totals) == 0 or not swift or max(map(int, swift)) == 0:
            raise RuntimeError('Both server test frameworks must execute tests')
        skipped = set(re.findall(r"Test Case '([^']+)' skipped", text))
        skipped |= set(re.findall(r'^\W*(?:Test|Suite) (?!Case )(.+?) skipped(?:[.:]|$)', text, re.M))
        if unexpected := sorted(skipped - EXPECTED_SKIPS):
            raise RuntimeError('Unexpected skipped tests: ' + ', '.join(unexpected))


def swiftpm_args(action, directory, *options):
    # A canceled compiler must never leave root-owned build artifacts in the runner checkout.
    # Each test-target swift-frontend peaks above 2 GiB; four at once exceed the 6 GiB job container (#602).
    return ['swift', action, '--package-path', 'server', '--scratch-path', str(directory / 'swift-build'),
            '--jobs', '2', *options]


def run_focused_test(env, destination, directory):
    # Swift6.1 Linux XCTest consumes Module.Class/method as its first positional argument.
    # Keep the full swift test above; avoid a second SwiftPM workspace/discovery invocation here.
    try:
        build = (directory / 'swift-build').resolve(strict=True)
        binary = (build / 'debug/swiftregistryPackageTests.xctest').resolve(strict=True)
        if (not build.is_relative_to(directory.resolve()) or not binary.is_relative_to(build)
                or not binary.is_file() or not os.access(binary, os.X_OK)):
            raise RuntimeError('Built Linux XCTest executable is unavailable')
    except OSError:
        raise RuntimeError('Built Linux XCTest executable is unavailable') from None
    selector = 'RegistryAPITests.S3SignedDownloadIntegrationTests/testSignedDownloadAndExpiryWithTLS'
    text = test_command([str(binary), selector], env, destination, 60)
    validate_output(text, focused=True)
    return text




def swiftpm_signing_certificates(directory):
    root = directory / 'signing-ca.pem'
    leaf = directory / 'signing-leaf.pem'
    root_key = directory / 'signing-ca.key'
    leaf_key = directory / 'signing-leaf.key'
    csr = directory / 'signing-leaf.csr'
    extensions = directory / 'signing-leaf.cnf'
    extensions.write_text('basicConstraints=critical,CA:FALSE\n'
                          'keyUsage=critical,digitalSignature\n'
                          'extendedKeyUsage=codeSigning\n')
    key_args = ['-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes']
    command(['openssl', 'req', '-x509', *key_args, '-days', '1', '-subj', '/CN=SwiftPM Package Fixture CA',
             '-addext', 'basicConstraints=critical,CA:TRUE', '-addext', 'keyUsage=critical,keyCertSign',
             '-keyout', str(root_key), '-out', str(root)])
    command(['openssl', 'req', '-new', *key_args, '-subj', '/CN=SwiftPM Package Fixture Publisher',
             '-keyout', str(leaf_key), '-out', str(csr)])
    command(['openssl', 'x509', '-req', '-in', str(csr), '-CA', str(root), '-CAkey', str(root_key),
             '-CAcreateserial', '-days', '1', '-extfile', str(extensions), '-out', str(leaf)])
    command(['openssl', 'verify', '-CAfile', str(root), str(leaf)])
    key_der = directory / 'signing-key.der'
    leaf_der = directory / 'signing-leaf.der'
    command(['openssl', 'pkcs8', '-topk8', '-nocrypt', '-in', str(leaf_key), '-outform', 'DER', '-out', str(key_der)])
    key_der.chmod(0o600)
    command(['openssl', 'x509', '-in', str(leaf), '-outform', 'DER', '-out', str(leaf_der)])
    root_key.unlink()
    leaf_key.unlink()
    return root, leaf_der, key_der
def run_native_swiftpm(env, directory, *, signed=False, trusted_oidc=False):
    run_id = uuid.uuid4().hex[:16]
    database = f'swiftregistry_test_swiftpm_live_{run_id}'
    bucket = f'swiftpm-live-{run_id}'
    db_options = ['--host=postgres', '--username=swiftregistry', '--no-password']
    db_environment = {**env, 'PGPASSWORD': 'swiftregistry'}
    command(['createdb', *db_options, database], env=db_environment)
    try:
        command(['curl', '--fail', '--silent', '--show-error', '--request', 'PUT',
                 '--aws-sigv4', 'aws:amz:us-east-1:s3', '--user', 'minioadmin:minioadmin',
                 f'http://minio:9000/{bucket}'], env=env)
        home = directory / f'swiftpm-home-{run_id}'
        home.mkdir(mode=0o700)
        fixture_env = {**env, 'RUN_SWIFTPM_LIVE_TESTS': '1', 'SWIFTPM_LIVE_RUN_ID': run_id,
                       'DATABASE_URL': f'postgres://swiftregistry:swiftregistry@postgres:5432/{database}',
                       'S3_BUCKET_ARTIFACTS': bucket, 'TOKEN_HASH_PEPPER': uuid.uuid4().hex,
                       'SWIFTPM_LIVE_TLS_CERT': str(directory / 'public.crt'),
                       'SWIFTPM_LIVE_TLS_KEY': str(directory / 'private.key'),
                       'HOME': str(home)}
        fixture_env.pop('RUN_REDIS_INTEGRATION_TESTS', None)
        fixture_env.pop('REDIS_TEST_URL', None)
        method = 'testRealSwiftPMPublishesPrivatePackage'
        if signed:
            ca, leaf, key = swiftpm_signing_certificates(directory)
            fixture_env.update(SWIFTPM_LIVE_SIGNING_CA=str(ca), SWIFTPM_LIVE_SIGNING_LEAF=str(leaf),
                               SWIFTPM_LIVE_SIGNING_KEY=str(key))
            method = 'testRealSwiftPMPublishesSignedPrivatePackage'
        if trusted_oidc:
            required = ('ACTIONS_ID_TOKEN_REQUEST_URL', 'ACTIONS_ID_TOKEN_REQUEST_TOKEN', 'GITHUB_REPOSITORY',
                        'GITHUB_REPOSITORY_ID', 'GITHUB_REPOSITORY_OWNER_ID', 'GITHUB_REF', 'GITHUB_WORKFLOW_REF',
                        'GITHUB_EVENT_NAME', 'GITHUB_JOB')
            if not all(os.environ.get(name) for name in required):
                raise RuntimeError('GitHub-issued workload identity context is missing')
            fixture_env.update({name: os.environ[name] for name in required})
            fixture_env.update(RUN_SWIFTPM_LIVE_TESTS='0', RUN_SWIFTPM_TRUSTED_OIDC_LIVE_TESTS='1',
                               TRUSTED_PUBLISHING_ENABLED='true')
            method = 'testRealGitHubOIDCExchangePublishesThroughNativeSwiftPM'
        selector = f'RegistryAPITests.SwiftPMPublishLiveTests/{method}'
        binary = directory / 'swift-build/debug/swiftregistryPackageTests.xctest'
        # FoundationNetworking uses the default CA bundle in this disposable container.
        system_roots = SYSTEM_CA_BUNDLE.read_bytes()
        fixture_roots = system_roots + b'\n' + (directory / 'ca.crt').read_bytes()
        try:
            SYSTEM_CA_BUNDLE.write_bytes(fixture_roots)
            output = test_command([str(binary), selector], fixture_env, directory / f'swiftpm-live-{run_id}.log', 180)
        finally:
            SYSTEM_CA_BUNDLE.write_bytes(system_roots)
        passed = rf"^Test Case 'SwiftPMPublishLiveTests\.{method}' passed"
        if len(re.findall(passed, output, re.M)) != 1 or not re.search(r'Executed 1 test, with 0 failures', output):
            raise RuntimeError('Exactly one executed, non-skipped native SwiftPM test is required')
    finally:
        command(['dropdb', *db_options, database], env=db_environment)


def run_full_suite(env, directory):
    name = f"swiftregistry_worker_template_{uuid.uuid4().hex[:16]}"
    db_options = ["--host=postgres", "--username=swiftregistry", "--no-password"]
    db_env = {**env, "PGPASSWORD": "swiftregistry"}
    if env.get("DATABASE_URL") != SERVICES["DATABASE_URL"]:
        raise RuntimeError("Worker database snapshots require the owned integration database")
    command(["createdb", *db_options, name], env=db_env)
    try:
        migration_env = {**env, "DATABASE_URL": f"postgres://swiftregistry:swiftregistry@postgres:5432/{name}"}
        cli = directory / "swift-build/debug/swiftregistry"
        command([str(cli), "migrate", "--env", "testing"], env=migration_env)
        tests_env = {**env, "SWIFTREGISTRY_WORKER_TEST_TEMPLATE": name}
        return test_command(swiftpm_args('test', directory), tests_env, directory / 'full-tests.log', 3600)
    finally:
        command(["dropdb", *db_options, name], env=db_env)


def binary_bytes(data):
    if len(data) != CADDY_SIZE or hashlib.sha256(data).hexdigest() != CADDY_SHA256:
        raise RuntimeError('Caddy archive size or checksum mismatch')
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:gz') as archive:
        member = archive.getmember('caddy')
        if not member.isfile() or not 0 < member.size <= 100_000_000:
            raise RuntimeError('Caddy archive entry must be a bounded regular file')
        binary = archive.extractfile(member).read(100_000_001)
        if len(binary) != member.size:
            raise RuntimeError('Caddy binary size mismatch')
        return binary


def project(source, cert, key):
    needle = '\n{\n\temail'
    if source.count(needle) != 1:
        raise RuntimeError('Unknown Caddy global configuration')
    additions = '\tauto_https off\n\tadmin off\n'
    tls = '\ttls ' + json.dumps(str(cert)) + ' ' + json.dumps(str(key)) + '\n'
    result = source.replace(needle, '\n{\n' + additions + '\temail', 1)
    for host in HOSTS:
        site = '{$' + host + '} {\n'
        if result.count(site) != 1:
            raise RuntimeError('Unknown Caddy fixture host')
        result = result.replace(site, site + tls, 1)
    if result.replace(additions, '').replace(tls, '') != source:
        raise RuntimeError('Caddy fixture changed production policy')
    return result


def copy_disabled_host_profile(directory, root=ROOT):
    contents = (root / 'infra/caddy/hosts/disabled.caddy').read_bytes()
    target = directory / 'hosts'
    target.mkdir(mode=0o700)
    (target / 'disabled.caddy').write_bytes(contents)


def command(args, *, env=None, timeout=30, input=None):
    result = subprocess.run(args, env=env, input=input, capture_output=True,
                            text=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError('Fixture command failed: ' + Path(args[0]).name)
    return result.stdout


def leader_exited(process):
    # Keep the leader PID reserved until its group is quiet.
    return os.waitid(os.P_PID, process.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT) is not None


def wait_for_leader(process, timeout):
    deadline = time.monotonic() + timeout
    while not leader_exited(process):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return False
        time.sleep(min(0.05, remaining))
    return True


def group_has_live_members(group):
    if sys.platform == 'darwin':
        # The operations tests also run on macOS, which has no procfs.
        for line in command(['/bin/ps', '-axo', 'pgid=,stat=']).splitlines():
            pgid, state = line.split()
            if int(pgid) == group and not state.startswith('Z'):
                return True
        return False

    for entry in Path('/proc').glob('[0-9]*/stat'):
        try:
            state, _, pgid, *_ = entry.read_bytes().rsplit(b')', 1)[1].split()
        except (FileNotFoundError, ProcessLookupError):
            continue
        if int(pgid) == group and state not in {b'Z', b'X'}:
            return True
    return False


def stop(process):
    if process is None or process.returncode is not None:
        return
    if not leader_exited(process):
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        wait_for_leader(process, 5)
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except PermissionError:
        # Darwin can return EPERM for a group consisting entirely of zombies.
        if sys.platform != 'darwin' or group_has_live_members(process.pid):
            raise
    deadline = time.monotonic() + 5
    while group_has_live_members(process.pid):
        if time.monotonic() >= deadline:
            raise RuntimeError('Owned fixture process group did not stop')
        time.sleep(0.05)
    process.wait(timeout=5)


def test_command(args, env, destination, timeout):
    process = None
    deadline = time.monotonic() + timeout
    try:
        with destination.open('wb') as output, selectors.DefaultSelector() as events:
            process = subprocess.Popen(args, cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                       start_new_session=True)
            events.register(process.stdout, selectors.EVENT_READ)
            size = 0
            decoder = codecs.getincrementaldecoder('utf-8')(errors='replace')
            while events.get_map():
                if time.monotonic() >= deadline:
                    raise RuntimeError('Server test command exceeded its deadline')
                for key, _ in events.select(max(0, min(1, deadline - time.monotonic()))):
                    data = os.read(key.fileobj.fileno(), 65536)
                    if not data:
                        events.unregister(key.fileobj)
                        continue
                    size += len(data)
                    if size > 64_000_000:
                        raise RuntimeError('Server test output exceeded its bound')
                    output.write(data)
                    sys.stdout.write(decoder.decode(data))
                    sys.stdout.flush()
            sys.stdout.write(decoder.decode(b'', final=True))
            if not wait_for_leader(process, max(0.1, deadline - time.monotonic())):
                raise RuntimeError('Server test command exceeded its deadline')
            stop(process)
        text = destination.read_text()
        if process.returncode:
            raise RuntimeError('Server test command failed')
        return text
    finally:
        stop(process)
        if process is not None and process.stdout is not None:
            process.stdout.close()


def certificates(directory):
    ca = directory / 'ca.cnf'
    leaf = directory / 'leaf.cnf'
    ca.write_text('[req]\ndistinguished_name=dn\nx509_extensions=v3\nprompt=no\n[dn]\n'
                  'CN=Ephemeral Artifact Fixture CA\n[v3]\nbasicConstraints=critical,CA:TRUE\n'
                  'keyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n'
                  'authorityKeyIdentifier=keyid,issuer\n')
    leaf.write_text('[req]\ndistinguished_name=dn\nreq_extensions=v3_req\nprompt=no\n[dn]\n'
                    'CN=localhost\n[v3_req]\nsubjectAltName=DNS:localhost,IP:127.0.0.1\n'
                    '[v3_leaf]\nbasicConstraints=critical,CA:FALSE\n'
                    'keyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n'
                    'subjectAltName=DNS:localhost,IP:127.0.0.1\nsubjectKeyIdentifier=hash\n'
                    'authorityKeyIdentifier=keyid,issuer\n')
    def openssl(*args):
        return command(['openssl', *map(str, args)])
    openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-days', '1',
            '-config', ca, '-keyout', directory / 'ca.key', '-out', directory / 'ca.crt')
    openssl('req', '-new', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-config', leaf,
            '-keyout', directory / 'private.key', '-out', directory / 'leaf.csr')
    openssl('x509', '-req', '-in', directory / 'leaf.csr', '-CA', directory / 'ca.crt',
            '-CAkey', directory / 'ca.key', '-CAcreateserial', '-days', '1', '-sha256',
            '-extfile', leaf, '-extensions', 'v3_leaf', '-out', directory / 'public.crt')
    openssl('verify', '-CAfile', directory / 'ca.crt', '-purpose', 'sslserver',
            '-verify_hostname', 'localhost', directory / 'public.crt')
    (directory / 'private.key').chmod(0o600)
    (directory / 'ca.key').unlink()


def ready(process, endpoint, ca):
    context = ssl.create_default_context(cafile=str(ca))
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        if leader_exited(process):
            raise RuntimeError('Owned Caddy exited before readiness')
        try:
            with urllib.request.urlopen(endpoint, context=context, timeout=1):
                raise RuntimeError('Fixture root route must remain blocked')
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return
            raise RuntimeError('Unexpected fixture root response') from None
        except (OSError, urllib.error.URLError):
            time.sleep(0.1)
    raise RuntimeError('Owned Caddy readiness deadline exceeded')


def trusted_oidc_main():
    if (platform.system() != 'Linux' or platform.machine() not in ['x86_64', 'amd64']
            or os.environ.get('GITHUB_ACTIONS') != 'true' or not Path('/.dockerenv').exists()
            or os.environ.get('GITHUB_JOB') != 'trusted-oidc-fixture'
            or os.environ.get('GITHUB_EVENT_NAME') != 'workflow_dispatch'
            or os.environ.get('GITHUB_REPOSITORY') != 'object-so/swiftregistry-io'
            or os.environ.get('GITHUB_REF') != 'refs/heads/feature/602-trusted-publisher-claims'):
        raise RuntimeError('The OIDC fixture belongs to the isolated manual GitHub job')
    expected = {name: value for name, value in SERVICES.items() if 'REDIS' not in name}
    if any(os.environ.get(name) != value for name, value in expected.items()):
        raise RuntimeError('Disposable PostgreSQL and MinIO configuration is required')
    run = os.environ.get('GITHUB_RUN_ID', '')
    attempt = os.environ.get('GITHUB_RUN_ATTEMPT', '')
    if not all(re.fullmatch(r'[1-9][0-9]*', number) for number in [run, attempt]):
        raise RuntimeError('Missing fixture ownership')
    version = command(['swift', '--version'])
    if not re.search(r'Swift version 6\.1(?:\D|$)', version):
        raise RuntimeError('Linux Swift 6.1 is required')

    # The job container owns /tmp. On cancellation, Docker stops all writers
    # and removes its writable layer, including any unfinished Swift checkout.
    temporary = Path('/tmp')
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix=f'sr-trusted-oidc-{run}-{attempt}-', dir=temporary) as name:
        directory = Path(name)
        directory.chmod(0o700)
        (directory / 'owner.json').write_text(json.dumps({
            'repository': os.environ['GITHUB_REPOSITORY'], 'run': run, 'attempt': attempt, 'job': 'trusted-oidc-fixture',
        }))
        home = directory / 'build-home'
        home.mkdir(mode=0o700)
        build_env = {key: os.environ[key] for key in
                     ('PATH', 'LANG', 'LC_ALL', 'CI', 'GITHUB_ACTIONS', 'LD_LIBRARY_PATH') if key in os.environ}
        build_env.update(HOME=str(home), TMPDIR=str(directory), GIT_TERMINAL_PROMPT='0')
        build = swiftpm_args('build', directory, '--build-tests', '--cache-path', str(directory / 'swift-cache'))
        test_command(build, build_env, directory / 'swift-build.log', 9600)
        certificates(directory)
        run_native_swiftpm({**build_env, **expected}, directory, trusted_oidc=True)
    if directory.exists():
        raise RuntimeError('Owned OIDC fixture directory remains')
    print('Native SwiftPM trusted GitHub OIDC fixture: one executed test, no skip; owned database and files removed', flush=True)


def main():
    if (platform.system() != 'Linux' or platform.machine() not in ['x86_64', 'amd64']
            or os.environ.get('GITHUB_ACTIONS') != 'true' or not Path('/.dockerenv').exists()):
        raise RuntimeError('This fixture belongs to the Linux X64 CI server container')
    if any(os.environ.get(key) != value for key, value in SERVICES.items()):
        raise RuntimeError('Disposable CI service configuration is required')
    required = consumer_required(ROOT)
    run, attempt = os.environ.get('GITHUB_RUN_ID', ''), os.environ.get('GITHUB_RUN_ATTEMPT', '')
    if (not all(re.fullmatch(r'[1-9][0-9]*', value) for value in [run, attempt])
            or os.environ.get('GITHUB_JOB') != 'server'):
        raise RuntimeError('CI run/attempt/server ownership is required')
    node = os.environ['CI_NODE_BINARY']
    if not Path(node).is_file() or not os.access(node, os.X_OK):
        raise RuntimeError('The bundled Node executable is required')
    print(command([node, '--version']).strip(), flush=True)
    print(command(['openssl', 'version']).strip(), flush=True)
    swift_version = command(['swift', '--version'])
    if not re.search(r'Swift version 6\.1(?:\D|$)', swift_version):
        raise RuntimeError('Linux Swift 6.1 is required')
    print(swift_version.strip(), flush=True)
    temporary = Path(os.environ['RUNNER_TEMP']).resolve(strict=True)
    process = None
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix=f'sr-signed-tls-{run}-{attempt}-', dir=temporary) as name:
        directory = Path(name)
        directory.chmod(0o700)
        (directory / 'owner.json').write_text(json.dumps({
            'repository': os.environ['GITHUB_REPOSITORY'], 'run': run, 'attempt': attempt, 'job': 'server'
        }))
        try:
            # Use the same process-group fence as the tests so cancellation reaps compiler writers before workspace cleanup.
            build_env = {key: os.environ[key] for key in
                         ['PATH', 'HOME', 'LANG', 'LC_ALL', 'TMPDIR', 'CI', 'GITHUB_ACTIONS', 'LD_LIBRARY_PATH'] if key in os.environ}
            build_env['GIT_TERMINAL_PROMPT'] = '0'
            test_command(swiftpm_args('build', directory, '--build-tests'),
                         build_env, directory / 'swift-build.log', 10800)
            archive = directory / 'caddy.tar.gz'
            command(['curl', '--fail', '--location', '--header', 'Accept: application/octet-stream',
                     '--proto', '=https', '--proto-redir', '=https',
                     '--connect-timeout', '10', '--max-time', '120', '--max-filesize', str(CADDY_SIZE),
                     '--output', str(archive), CADDY_URL], timeout=130)
            binary = directory / 'caddy'
            with archive.open('rb') as downloaded:
                data = downloaded.read(CADDY_SIZE + 1)
            binary.write_bytes(binary_bytes(data))
            binary.chmod(0o700)
            if not command([str(binary), 'version']).startswith('v2.11.4 '):
                raise RuntimeError('Unexpected Caddy runtime version')
            certificates(directory)
            with socket.socket() as bound, socket.socket() as redirect:
                bound.bind(('127.0.0.1', 0))
                redirect.bind(('127.0.0.1', 0))
                port = bound.getsockname()[1]
                redirect_port = redirect.getsockname()[1]
            endpoint = 'https://localhost:' + str(port)
            source = (ROOT / 'infra/caddy/Caddyfile').read_text()
            copy_disabled_host_profile(directory)
            config = directory / 'Caddyfile'
            config.write_text(project(source, directory / 'public.crt', directory / 'private.key'))
            environment = {key: os.environ[key] for key in ['PATH', 'LANG', 'LC_ALL'] if key in os.environ}
            environment.update(PUBLIC_HOST=f'public.fixture.invalid:{port}', APP_HOST=f'app.fixture.invalid:{port}',
                               REGISTRY_HOST=f'registry.fixture.invalid:{port}', ARTIFACT_HOST=f'localhost:{port}',
                               REDIRECT_HOSTS=f'www.fixture.invalid:{port}',
                               REDIRECT_HOSTS_HTTP=f'http://www.fixture.invalid:{redirect_port}',
                               S3_BUCKET_ARTIFACTS=SIGNED_BUCKET, MAX_REQUEST_BODY='256MB',
                               ACME_EMAIL='fixture@fixture.invalid', ACME_CA='https://acme.fixture.invalid',
                               XDG_DATA_HOME=str(directory / 'data'), XDG_CONFIG_HOME=str(directory / 'config'))
            probe_env = {key: os.environ[key] for key in ['PATH', 'LANG', 'LC_ALL'] if key in os.environ}
            probe_env.update(MINIO_ARTIFACT_ENDPOINT=endpoint, MINIO_ARTIFACT_CA_FILE=str(directory / 'ca.crt'))
            helper = str(ROOT / 'scripts/test-private-artifact-edge.mjs')
            log = directory / 'caddy.log'
            with log.open('a') as output:
                process = subprocess.Popen([str(binary), 'run', '--adapter', 'caddyfile', '--config', str(config)],
                                           env=environment, stdout=output, stderr=subprocess.STDOUT,
                                           start_new_session=True)
                ready(process, endpoint, directory / 'ca.crt')
                print(command([node, helper, 'regression'], env=probe_env, timeout=90), end='', flush=True)
                tests_env = test_environment(endpoint, directory / 'ca.crt')
                full = run_full_suite(tests_env, directory)
                validate_output(full, focused=False)
                run_native_swiftpm(tests_env, directory)
                print('Native SwiftPM TLS: exactly one executed test, no skip; fixture database dropped', flush=True)
                run_native_swiftpm(tests_env, directory, signed=True)
                print('Signed native SwiftPM TLS: exactly one executed test, no skip; fixture database dropped', flush=True)
                if required:
                    run_focused_test(tests_env, directory / 'signed-test.log', directory)
                    print('Current consumer signed TLS: exactly one executed test, no skip', flush=True)
                else:
                    print('Signed consumer absent in this revision; HTTPS protocol fixture is not consumer proof', flush=True)
                stop(process)
                if config.read_text().count('reverse_proxy minio:9000') != 1:
                    raise RuntimeError('Unknown artifact upstream configuration')
                # Reserve a non-listening port so another process cannot become the failure backend.
                with socket.socket() as refused:
                    refused.bind(('127.0.0.1', 0))
                    target = 'reverse_proxy 127.0.0.1:' + str(refused.getsockname()[1])
                    config.write_text(config.read_text().replace('reverse_proxy minio:9000', target, 1))
                    process = subprocess.Popen([str(binary), 'run', '--adapter', 'caddyfile', '--config', str(config)],
                                               env=environment, stdout=output, stderr=subprocess.STDOUT,
                                               start_new_session=True)
                    ready(process, endpoint, directory / 'ca.crt')
                    print(command([node, helper, 'upstream-failure'], env=probe_env, timeout=30), end='')
                    stop(process)
                    output.flush()
                    if log.stat().st_size > 2_000_000:
                        raise RuntimeError('Fixture log exceeded its bound')
                    print(command([node, helper, 'logs'], env=probe_env, input=log.read_text()), end='')
        finally:
            stop(process)
    if directory.exists():
        raise RuntimeError('Owned signed TLS fixture directory remains')
    print('Signed TLS fixture process, certificates and files reclaimed', flush=True)


if __name__ == '__main__':
    def cancelled(number, frame):
        raise SystemExit(128 + number)
    for item in [signal.SIGTERM, signal.SIGHUP]:
        signal.signal(item, cancelled)
    try:
        if sys.argv[1:] == ['--trusted-oidc']:
            trusted_oidc_main()
        elif not sys.argv[1:]:
            main()
        else:
            raise RuntimeError('Unknown fixture mode')
    except Exception as error:
        print('Signed TLS fixture failed: ' + type(error).__name__ + ': ' + str(error), file=sys.stderr)
        raise SystemExit(1)
