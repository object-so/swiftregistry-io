"""Run the publication lifecycle with fake Docker/registry and real temporary files."""
import contextlib
import io
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location('minio_publisher', ROOT / 'scripts/publish-minio-image.py')
PUBLISHER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PUBLISHER)


class MinioPublisherTests(unittest.TestCase):
    def exercise(self, case='valid', changes=None):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            producer = root / 'producer'
            producer.mkdir()
            for name in ['minio.Dockerfile', 'minio-get-object-denial.patch', 'minio-security-dependencies.patch']:
                (producer / name).write_text('fixture-' + name)
            env = {'GITHUB_REPOSITORY': PUBLISHER.REPOSITORY, 'GITHUB_EVENT_NAME': 'workflow_dispatch',
                   'GITHUB_REF': 'refs/heads/main', 'PUBLISH_MINIO_IMAGE': 'true', 'GITHUB_RUN_ID': '42',
                   'GITHUB_RUN_ATTEMPT': '1', 'PRODUCER_SHA': 'c' * 40, 'GITHUB_SHA': 'a' * 40,
                   'MINIO_PUBLISH_TOKEN': 'publication-test-secret', 'GITHUB_ACTOR': 'fixture',
                   'RUNNER_TEMP': str(root), 'PRODUCER_SOURCE': str(producer),
                   'DOCKER_AUTH_CONFIG': '{"auths":{}}'}
            env.update(changes or {})
            candidate = 'sr-minio-42-1:candidate'
            target = 'ghcr.io/' + PUBLISHER.PACKAGE + ':producer-' + 'c' * 40
            labels = {PUBLISHER.OWNER: PUBLISHER.REPOSITORY, PUBLISHER.OWNER + '.run': '42',
                      PUBLISHER.OWNER + '.attempt': '1', PUBLISHER.OWNER + '.producer': 'c' * 40,
                      'org.opencontainers.image.source': 'https://github.com/' + PUBLISHER.REPOSITORY}
            if case == 'unowned': labels.pop(PUBLISHER.OWNER + '.producer')
            metadata = {'Id': 'validated-image', 'Config': {'Labels': labels}}
            state = {'tag': case == 'local-exists', 'proof': False, 'published': False, 'calls': [], 'http': []}

            def command(args, env=None, data=None, timeout=30):
                state['calls'].append(args)
                if env is not None: self.assertNotIn('DOCKER_AUTH_CONFIG', env)
                self.assertNotIn('publication-test-secret', args)
                if args[1:3] == ['image', 'inspect']:
                    if args[3] == candidate or (args[3] == target and state['tag']):
                        image = dict(metadata)
                        if case == 'tag-changed' and args[3] == target: image['Id'] = 'foreign-image'
                        return 0, json.dumps([image]), ''
                    return 1, '', 'No such image'
                if args[1:3] == ['container', 'inspect']:
                    if state['proof']:
                        return 0, json.dumps([{'Config': {'Labels': labels}}]), ''
                    return 1, '', 'No such container'
                if args[1:3] == ['context', 'inspect']: return 0, 'unix:///fixture/docker.sock', ''
                if args[1] == 'info': return 0, ('other' if case == 'daemon' and env else 'fixture-daemon'), ''
                if args[1] == 'create': state['proof'] = True; return 0, 'proof-container', ''
                if args[1] == 'cp':
                    source = args[2].split('/licenses/', 1)[1]
                    if case == 'license-missing': return 1, '', 'file missing'
                    if case == 'license-symlink':
                        Path(args[3]).symlink_to(producer / 'minio.Dockerfile')
                        return 0, '', ''
                    data = ('fixture-' + source.rsplit('/', 1)[-1]).encode()
                    if case == 'recipe-mismatch' and source.endswith('minio.Dockerfile'): data = b'wrong recipe'
                    Path(args[3]).write_bytes(data)
                    return 0, '', ''
                if args[1] == 'rm': state['proof'] = False; return 0, '', ''
                if args[1] == 'login':
                    self.assertEqual(data, 'publication-test-secret')
                    self.assertEqual(Path(env['DOCKER_CONFIG']).stat().st_mode & 0o777, 0o700)
                    config = Path(env['DOCKER_CONFIG']) / 'config.json'
                    self.assertEqual(json.loads(config.read_text()), {'auths': {'ghcr.io': {}}})
                    self.assertEqual(config.stat().st_mode & 0o777, 0o600)
                    config.write_text(data)
                    return (1 if case == 'login' else 0), '', ''
                if args[1] == 'tag': state['tag'] = True; return 0, '', ''
                if args[1] == 'push':
                    if case == 'push': return 1, '', 'push outcome unknown'
                    state['published'] = True
                    output = 'fixture: digest: sha256:' + 'd' * 64 + ' size: 123'
                    return (0, '', output) if case == 'stderr-digest' else (0, output, '')
                if args[1:3] == ['image', 'rm']:
                    if case == 'cleanup': return 1, '', 'removal failed'
                    state['tag'] = False
                    return 0, '', ''
                self.fail('Unexpected Docker operation: ' + repr(args))

            def fetch(url, method='GET', headers=None):
                state['http'].append((url, method))
                self.assertNotIn('publication-test-secret', url)
                if 'api.github.com' in url:
                    if '/orgs/' in url:
                        if case == 'package-unknown': return 403, {}, b''
                        if case == 'package-absent': return 404, {}, b''
                        value = {'id': 16339864, 'name': 'swiftregistry-io-minio', 'package_type': 'container',
                                 'visibility': 'public' if case == 'package-public' else 'private',
                                 'owner': {'login': 'object-so'}}
                        if case in ['existing-private', 'package-foreign']:
                            value['repository'] = {'id': 1272325479,
                                'full_name': 'foreign/repo' if case == 'package-foreign' else PUBLISHER.REPOSITORY}
                        return 200, {}, json.dumps(value).encode()
                    if '/git/ref/' in url:
                        value = {'object': {'sha': ('b' if case == 'stale-main' else 'a') * 40}}
                    elif '/attempts/' in url:
                        value = {'total_count': 1, 'jobs': [{'name': 'ci-success', 'status': 'completed',
                                                           'conclusion': 'failure' if case == 'ci' else 'success'}]}
                    else:
                        value = {'workflow_runs': [{'id': 42, 'run_attempt': 1, 'path': '.github/workflows/ci.yml',
                                                    'event': 'push', 'head_branch': 'main', 'head_sha': 'a' * 40,
                                                    'status': 'completed', 'conclusion': 'success'}]}
                    return 200, {}, json.dumps(value).encode()
                if '/token?' in url: return 200, {}, b'{"token":"registry-test-token"}'
                self.assertEqual(method, 'HEAD')
                if not state['published']:
                    return (200 if case == 'remote-exists' else 403 if case == 'registry-unknown' else 404), {}, b''
                return 200, {'Docker-Content-Digest': 'sha256:' + ('e' if case == 'digest' else 'd') * 64}, b''

            with patch.dict(os.environ, env, clear=True), patch.object(PUBLISHER, 'command', command), patch.object(PUBLISHER, 'fetch', fetch):
                if case in ['valid', 'existing-private', 'stderr-digest'] and not changes:
                    result = PUBLISHER.publish(candidate)
                    self.assertEqual(result['digest'], 'sha256:' + 'd' * 64)
                    self.assertEqual(len(result['source_license_sha256']), 7)
                    self.assertNotIn('publication-test-secret', json.dumps(result))
                else:
                    with self.assertRaises(PUBLISHER.PublicationError): PUBLISHER.publish(candidate)
            self.assertFalse(list(root.glob('sr-minio-source-*')), 'Authentication directory leaked')
            self.assertFalse(state['proof'], 'Traceability container leaked')
            self.assertTrue(all(method in ['GET', 'HEAD'] for _, method in state['http']))
            if case not in ['cleanup', 'tag-changed', 'local-exists']: self.assertFalse(state['tag'])
            if changes:
                self.assertEqual(state['calls'], [])
                self.assertEqual(state['http'], [])
            if case in ['remote-exists', 'local-exists', 'registry-unknown', 'ci', 'stale-main', 'unowned']:
                self.assertFalse(any(args[1] == 'push' for args in state['calls']))
            if case == 'tag-changed': self.assertFalse(any(args[1:3] == ['image', 'rm'] for args in state['calls']))

    def test_validated_image_publication_preserves_identity_and_removes_credentials(self):
        for case in ['valid', 'existing-private', 'stderr-digest']:
            with self.subTest(case=case): self.exercise(case)

    def test_ref_permissions_metadata_and_ownership_fail_before_upload(self):
        for changes in [{'GITHUB_EVENT_NAME': 'pull_request'}, {'GITHUB_REF': 'refs/heads/other'},
                        {'GITHUB_REPOSITORY': 'foreign/repo'}, {'PUBLISH_MINIO_IMAGE': 'false'}]:
            with self.subTest(changes=changes): self.exercise(changes=changes)
        for case in ['unowned', 'stale-main', 'ci', 'remote-exists', 'local-exists', 'registry-unknown',
                     'package-unknown', 'package-foreign', 'package-public', 'package-absent']:
            with self.subTest(case=case): self.exercise(case)

    def test_failure_cleanup_does_not_delete_published_or_foreign_artifacts(self):
        for case in ['daemon', 'license-missing', 'license-symlink', 'recipe-mismatch', 'login', 'push',
                     'digest', 'cleanup', 'tag-changed']:
            with self.subTest(case=case): self.exercise(case)

    def test_exact_existing_package_identity_with_token_dependent_repository_shape(self):
        valid = {'id': 16339864, 'name': 'swiftregistry-io-minio', 'package_type': 'container',
                 'visibility': 'private', 'owner': {'login': 'object-so'}}
        for repository in ['absent', None, {'id': 1272325479, 'full_name': PUBLISHER.REPOSITORY}]:
            value = dict(valid)
            if repository != 'absent': value['repository'] = repository
            with self.subTest(repository=repository), patch.object(PUBLISHER, 'fetch', return_value=(200, {}, json.dumps(value).encode())):
                result = PUBLISHER.require_package_scope('fixture-token')
                self.assertEqual(result['package_id'], 16339864)
                self.assertFalse(result['publication_gate_passed'])
        invalid = [dict(valid, id=16339865), dict(valid, visibility='public'), dict(valid, name='foreign'),
                   dict(valid, package_type='npm'), dict(valid, owner={'login': 'foreign'}),
                   dict(valid, owner=None), dict(valid, repository={}), dict(valid, repository=[]),
                   dict(valid, repository={'id': 1, 'full_name': PUBLISHER.REPOSITORY}),
                   dict(valid, repository={'id': 1272325479, 'full_name': 'foreign/repo'})]
        for value in invalid + [[], None]:
            with self.subTest(value=value), patch.object(PUBLISHER, 'fetch', return_value=(200, {}, json.dumps(value).encode())):
                with self.assertRaises(PUBLISHER.PublicationError): PUBLISHER.require_package_scope('fixture-token')
        for status, body in [(404, b''), (403, b''), (200, b'{bad')]:
            with self.subTest(status=status), patch.object(PUBLISHER, 'fetch', return_value=(status, {}, body)):
                with self.assertRaises(PUBLISHER.PublicationError): PUBLISHER.require_package_scope('fixture-token')

    def test_read_only_destination_cli_uses_same_check_without_docker(self):
        value = {'id': 16339864, 'name': 'swiftregistry-io-minio', 'package_type': 'container',
                 'visibility': 'private', 'owner': {'login': 'object-so'}, 'repository': None}
        env = {'GITHUB_REPOSITORY': PUBLISHER.REPOSITORY, 'GITHUB_EVENT_NAME': 'workflow_dispatch',
               'GITHUB_REF': 'refs/heads/main', 'PUBLISH_MINIO_IMAGE': 'true', 'MINIO_PUBLISH_TOKEN': 'fixture-secret'}
        for status in [200, 404]:
            output, errors = io.StringIO(), io.StringIO()
            with self.subTest(status=status), patch.dict(os.environ, env, clear=True), \
                 patch.object(PUBLISHER.sys, 'argv', ['publish-minio-image.py', '--check-destination']), \
                 patch.object(PUBLISHER.signal, 'signal'), patch.object(PUBLISHER, 'command') as command, \
                 patch.object(PUBLISHER, 'fetch', return_value=(status, {}, json.dumps(value).encode())) as fetch, \
                 contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
                if status == 200:
                    PUBLISHER.main()
                    self.assertFalse(json.loads(output.getvalue())['publication_gate_passed'])
                else:
                    with self.assertRaises(SystemExit) as result: PUBLISHER.main()
                    self.assertEqual(result.exception.code, 1)
                command.assert_not_called();self.assertEqual(fetch.call_count, 1)
                self.assertNotIn('fixture-secret', output.getvalue() + errors.getvalue())

    def test_metadata_redirect_cannot_forward_credentials(self):
        with self.assertRaises(PUBLISHER.PublicationError): PUBLISHER.NoRedirect().redirect_request(None, None, None, None, None, None)
