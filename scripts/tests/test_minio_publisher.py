"""Run the publication lifecycle with fake Docker/registry and real temporary files."""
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
                        if case == 'existing-private':
                            return 200, {}, json.dumps({'repository': {'full_name': PUBLISHER.REPOSITORY}, 'visibility': 'private'}).encode()
                        if case == 'package-unknown': return 403, {}, b''
                        if case in ['package-foreign', 'package-public']:
                            return 200, {}, json.dumps({'repository': {'full_name': 'foreign/repo' if case == 'package-foreign' else PUBLISHER.REPOSITORY}, 'visibility': 'public' if case == 'package-public' else 'private'}).encode()
                        return 404, {}, b''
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
                     'package-unknown', 'package-foreign', 'package-public']:
            with self.subTest(case=case): self.exercise(case)

    def test_failure_cleanup_does_not_delete_published_or_foreign_artifacts(self):
        for case in ['daemon', 'license-missing', 'license-symlink', 'recipe-mismatch', 'login', 'push',
                     'digest', 'cleanup', 'tag-changed']:
            with self.subTest(case=case): self.exercise(case)

    def test_metadata_redirect_cannot_forward_credentials(self):
        with self.assertRaises(PUBLISHER.PublicationError): PUBLISHER.NoRedirect().redirect_request(None, None, None, None, None, None)
