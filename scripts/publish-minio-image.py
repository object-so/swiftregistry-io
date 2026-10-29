#!/usr/bin/env python3
"""Publish the already validated, owned MinIO image; never overwrite a tag."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

REPOSITORY = 'object-so/swiftregistry-io'
PACKAGE = 'object-so/swiftregistry-io-minio'
PACKAGE_ID = 16339864
REPOSITORY_ID = 1272325479
OWNER = 'io.swiftregistry.minio-ci'
LICENSE_FILES = ['minio/LICENSE', 'go/LICENSE', 'minio/go.mod', 'minio/go.sum',
                 'minio/minio-get-object-denial.patch', 'minio/minio-security-dependencies.patch',
                 'minio/minio.Dockerfile']


class PublicationError(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        raise PublicationError('Metadata redirects are not allowed')


def fetch(url, method='GET', headers=None):
    request = urllib.request.Request(url, method=method, headers=headers or {})
    try:
        with urllib.request.build_opener(NoRedirect).open(request, timeout=20) as response:
            body = response.read(2_000_001)
            if len(body) > 2_000_000:
                raise PublicationError('Oversized publication metadata')
            return response.status, dict(response.headers), body
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers), b''


def command(args, env=None, data=None, timeout=30):
    process = subprocess.Popen(args, env=env, text=True, stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
    try:
        stdout, stderr = process.communicate(data, timeout=timeout)
    except BaseException:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.communicate(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()
        raise
    return process.returncode, stdout.strip(), stderr


def checked(args, **kwargs):
    code, stdout, _ = command(args, **kwargs)
    if code:
        raise PublicationError('Publication Docker operation failed')
    return stdout


def inspect(kind, reference, env=None):
    code, stdout, stderr = command(['docker', kind, 'inspect', reference], env=env)
    if code == 0:
        return json.loads(stdout)[0]
    if re.search(r'No such (?:image|container|object)', stderr, re.I):
        return None
    raise PublicationError('Cannot establish local image ownership or absence')


def image(reference, env=None):
    return inspect('image', reference, env)


def traceability(candidate, prefix, expected, directory):
    name = prefix + '-helper-6'
    if inspect('container', name) is not None:
        raise PublicationError('Traceability container name already exists')
    args = ['docker', 'create', '--name', name, '--network', 'none', '--cpus', '0.25', '--memory', '64m']
    for key in [OWNER, OWNER + '.run', OWNER + '.attempt', OWNER + '.producer']:
        args += ['--label', key + '=' + expected[key]]
    identity = None
    try:
        identity = checked(args + ['--entrypoint', '/bin/true', candidate])
        result = {}
        for number, source in enumerate(LICENSE_FILES):
            destination = directory / ('license-' + str(number))
            checked(['docker', 'cp', identity + ':/licenses/' + source, str(destination)])
            if destination.is_symlink() or not destination.is_file():
                raise PublicationError('Image traceability entry is not a regular file')
            data = destination.read_bytes()
            if not data:
                raise PublicationError('Image source/license traceability file is empty')
            result[source] = hashlib.sha256(data).hexdigest()
        for source in ['minio.Dockerfile', 'minio-get-object-denial.patch', 'minio-security-dependencies.patch']:
            original = Path(os.environ['PRODUCER_SOURCE']) / source
            if result['minio/' + source] != hashlib.sha256(original.read_bytes()).hexdigest():
                raise PublicationError('Image recipe or patch differs from the validated producer')
        return result
    finally:
        if identity:
            current = inspect('container', identity)
            if current is not None:
                if any(current['Config'].get('Labels', {}).get(k) != expected[k]
                       for k in [OWNER, OWNER + '.run', OWNER + '.attempt', OWNER + '.producer']):
                    raise PublicationError('Traceability container ownership changed; preserved')
                checked(['docker', 'rm', '-f', identity])
                if inspect('container', identity) is not None:
                    raise PublicationError('Traceability container remains')


def require_main_ci(token, sha):
    headers = {'Authorization': 'Bearer ' + token, 'Accept': 'application/vnd.github+json',
               'X-GitHub-Api-Version': '2022-11-28'}

    def api(path):
        status, _, body = fetch('https://api.github.com/repos/' + REPOSITORY + '/' + path, headers=headers)
        if status != 200:
            raise PublicationError('Cannot verify current main CI')
        return json.loads(body)

    if api('git/ref/heads/main')['object']['sha'] != sha:
        raise PublicationError('Publication source is no longer current main')
    runs = api('actions/runs?' + urllib.parse.urlencode(
        {'event': 'push', 'branch': 'main', 'head_sha': sha, 'per_page': 100}))['workflow_runs']
    runs = [r for r in runs if r['path'] == '.github/workflows/ci.yml' and r['event'] == 'push'
            and r['head_branch'] == 'main' and r['head_sha'] == sha]
    if not runs:
        raise PublicationError('Current main push CI is missing')
    run = max(runs, key=lambda r: r['id'])
    if run['status'] != 'completed' or run['conclusion'] != 'success':
        raise PublicationError('Current main push CI has not succeeded')
    jobs = api(f"actions/runs/{int(run['id'])}/attempts/{int(run['run_attempt'])}/jobs?per_page=100")
    gate = [j for j in jobs['jobs'] if j['name'] == 'ci-success']
    if (jobs['total_count'] != len(jobs['jobs']) or len(gate) != 1 or gate[0]['conclusion'] != 'success'
            or any(j['status'] != 'completed' or j['conclusion'] not in ('success', 'skipped') for j in jobs['jobs'])):
        raise PublicationError('Current main ci-success evidence is incomplete')


def registry_authorization(token, actor):
    basic = base64.b64encode((actor + ':' + token).encode()).decode()
    query = urllib.parse.urlencode({'service': 'ghcr.io', 'scope': 'repository:' + PACKAGE + ':pull,push'})
    status, _, body = fetch('https://ghcr.io/token?' + query, headers={'Authorization': 'Basic ' + basic})
    if status != 200:
        raise PublicationError('Registry authorization failed')
    bearer = json.loads(body).get('token')
    if not isinstance(bearer, str) or not bearer:
        raise PublicationError('Registry token response is invalid')
    return {'Authorization': 'Bearer ' + bearer,
            'Accept': 'application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json'}


def registry_headers(token, actor, tag):
    headers = registry_authorization(token, actor)
    url = 'https://ghcr.io/v2/' + PACKAGE + '/manifests/' + tag
    status, _, _ = fetch(url, method='HEAD', headers=headers)
    if status == 200:
        raise PublicationError('Immutable publication tag already exists')
    if status != 404:
        raise PublicationError('Cannot establish registry tag absence')
    return url, headers


def require_package_scope(token):
    status, _, body = fetch('https://api.github.com/orgs/object-so/packages/container/swiftregistry-io-minio',
                            headers={'Authorization': 'Bearer ' + token,
                                     'Accept': 'application/vnd.github+json',
                                     'X-GitHub-Api-Version': '2022-11-28'})
    if status != 200:
        raise PublicationError('Cannot verify pinned destination package; preserved')
    try:
        package = json.loads(body)
    except (ValueError, UnicodeError):
        raise PublicationError('Destination package metadata is malformed; preserved') from None
    if (not isinstance(package, dict) or type(package.get('id')) is not int
            or package['id'] != PACKAGE_ID or package.get('name') != 'swiftregistry-io-minio'
            or package.get('package_type') != 'container' or package.get('visibility') != 'private'
            or not isinstance(package.get('owner'), dict) or package['owner'].get('login') != 'object-so'):
        raise PublicationError('Destination does not match the pinned private package; preserved')
    repository = package.get('repository')
    if repository is not None and (not isinstance(repository, dict)
            or type(repository.get('id')) is not int or repository['id'] != REPOSITORY_ID
            or repository.get('full_name') != REPOSITORY):
        raise PublicationError('Destination repository metadata contradicts the pin; preserved')
    return {'package_id': PACKAGE_ID, 'target_identity_verified': True,
            'repository_details_present': repository is not None,
            'repository_link_verified': repository is not None, 'publication_gate_passed': False}


def publish(candidate):
    env = os.environ
    if (env.get('GITHUB_REPOSITORY') != REPOSITORY or env.get('GITHUB_EVENT_NAME') != 'workflow_dispatch'
            or env.get('GITHUB_REF') != 'refs/heads/main' or env.get('PUBLISH_MINIO_IMAGE') != 'true'):
        raise PublicationError('Publication requires explicit manual main dispatch')
    run, attempt, producer, sha = [env.get(k, '') for k in
                                  ['GITHUB_RUN_ID', 'GITHUB_RUN_ATTEMPT', 'PRODUCER_SHA', 'GITHUB_SHA']]
    if not all(re.fullmatch(r'[1-9][0-9]*', value) for value in [run, attempt]) or not all(
            re.fullmatch(r'[0-9a-f]{40}', value) for value in [producer, sha]):
        raise PublicationError('Invalid publication identity')
    prefix = f'sr-minio-{run}-{attempt}'
    if candidate != prefix + ':candidate':
        raise PublicationError('Candidate name is not owned by this attempt')
    before = image(candidate)
    expected = {OWNER: REPOSITORY, OWNER + '.run': run, OWNER + '.attempt': attempt, OWNER + '.producer': producer,
                'org.opencontainers.image.source': 'https://github.com/' + REPOSITORY}
    if not before or any(before['Config'].get('Labels', {}).get(k) != v for k, v in expected.items()):
        raise PublicationError('Candidate image ownership or source mismatch')
    token, actor = env.get('MINIO_PUBLISH_TOKEN', ''), env.get('GITHUB_ACTOR', '')
    if not token or not re.fullmatch(r'[A-Za-z0-9_\[\]-]+', actor):
        raise PublicationError('Publication credentials are unavailable')
    require_main_ci(token, sha)
    require_package_scope(token)
    tag = 'producer-' + producer
    target = 'ghcr.io/' + PACKAGE + ':' + tag
    if image(target) is not None:
        raise PublicationError('Publication local tag already exists')
    url, headers = registry_headers(token, actor, tag)
    endpoint = checked(['docker', 'context', 'inspect', '--format', '{{.Endpoints.docker.Host}}'])
    if not endpoint.startswith('unix://'):
        raise PublicationError('Publication must use the verified local Docker daemon')
    daemon = checked(['docker', 'info', '--format', '{{.ID}}'])
    if not daemon:
        raise PublicationError('Docker daemon identity is missing')
    directory = Path(env['RUNNER_TEMP']).resolve(strict=True) / f'sr-minio-source-{run}-{attempt}.{secrets.token_hex(8)}'
    directory.mkdir(mode=0o700)
    docker_env = dict(env, DOCKER_CONFIG=str(directory), DOCKER_HOST=endpoint, DOCKER_CONTEXT='')
    docker_env.pop('DOCKER_AUTH_CONFIG', None)
    made_tag = False
    try:
        # A nonempty auth map prevents native credential-helper autodiscovery.
        config = directory / 'config.json'
        config.write_text('{"auths":{"ghcr.io":{}}}\n')
        config.chmod(0o600)
        if checked(['docker', 'info', '--format', '{{.ID}}'], env=docker_env) != daemon:
            raise PublicationError('Isolated registry authentication selected a different daemon')
        licenses = traceability(candidate, prefix, expected, directory)
        checked(['docker', 'login', 'ghcr.io', '--username', actor, '--password-stdin'], env=docker_env, data=token)
        checked(['docker', 'tag', candidate, target], env=docker_env)
        made_tag = True
        if image(target, docker_env)['Id'] != before['Id']:
            raise PublicationError('Publication tag changed the validated image identity')
        require_main_ci(token, sha)
        code, stdout, stderr = command(['docker', 'push', target], env=docker_env, timeout=180)
        if code:
            raise PublicationError('Registry push failed; remote outcome requires inspection')
        output = stdout + '\n' + stderr
        match = re.search(r'digest:\s*(sha256:[0-9a-f]{64})', output)
        # Push may outlive the registry's short-lived bearer; renew metadata auth, not the upload.
        status, published_headers, _ = fetch(url, method='HEAD', headers=registry_authorization(token, actor))
        digest = next((v for k, v in published_headers.items() if k.lower() == 'docker-content-digest'), None)
        if status != 200 or not match or digest != match.group(1):
            raise PublicationError('Published digest does not match the completed push')
        result = {'image': target, 'digest': digest, 'producer': producer, 'workflow_sha': sha,
                  'validated_image_identity_preserved': True, 'source_license_sha256': licenses}
        if env.get('GITHUB_STEP_SUMMARY'):
            with Path(env['GITHUB_STEP_SUMMARY']).open('a') as summary:
                summary.write('MinIO publication: `' + target + '@' + digest + '`\n')
        return result
    finally:
        try:
            if made_tag:
                current = image(target, docker_env)
                if current is not None:
                    if current['Id'] != before['Id']:
                        raise PublicationError('Publication local tag ownership changed; preserved')
                    checked(['docker', 'image', 'rm', target], env=docker_env)
                    if image(target, docker_env) is not None:
                        raise PublicationError('Publication local tag remains')
        finally:
            shutil.rmtree(directory)
            if directory.exists():
                raise PublicationError('Publication credentials remain')


def main():
    def interrupted(number, _frame):
        raise SystemExit(128 + number)
    for sig in [signal.SIGTERM, signal.SIGHUP]:
        signal.signal(sig, interrupted)
    try:
        if sys.argv[1:] == ['--check-destination']:
            env = os.environ
            if (env.get('GITHUB_REPOSITORY') != REPOSITORY or env.get('GITHUB_EVENT_NAME') != 'workflow_dispatch'
                    or env.get('GITHUB_REF') != 'refs/heads/main' or env.get('PUBLISH_MINIO_IMAGE') != 'true'
                    or not env.get('MINIO_PUBLISH_TOKEN')):
                raise PublicationError('Destination check requires explicit manual main publication context')
            print(json.dumps(require_package_scope(env['MINIO_PUBLISH_TOKEN'])))
            return
        if len(sys.argv) != 2:
            raise PublicationError('Expected exactly one validated candidate image')
        print(json.dumps(publish(sys.argv[1])))
    except PublicationError as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
    except Exception as error:
        print('MinIO publication failed (' + type(error).__name__ + ')', file=sys.stderr)
        raise SystemExit(1)


if __name__ == '__main__':
    main()
