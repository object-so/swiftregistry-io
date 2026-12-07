"""Enterprise publication must stay on tag-only self-hosted jobs with OIDC verification."""
from pathlib import Path
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]


class EnterpriseReleaseTests(unittest.TestCase):
    def setUp(self):
        self.caller = yaml.safe_load((ROOT / '.github/workflows/release.yml').read_text())
        self.workflow = yaml.safe_load((ROOT / '.github/workflows/release-jobs.yml').read_text())
        self.job = self.workflow['jobs']['enterprise-images']

    def test_tag_trigger_and_release_dependency(self):
        trigger = self.caller.get('on', self.caller.get(True))
        self.assertEqual(trigger['push']['tags'], ['v*.*.*'])
        self.assertEqual(self.job['if'], "github.repository == 'object-so/swiftregistry-io' && github.ref_type == 'tag'")
        self.assertEqual(self.job['needs'], 'release')
        self.assertEqual(self.caller['jobs']['publish']['uses'],
                         'object-so/swiftregistry-io/.github/workflows/release-jobs.yml@main')
        self.assertIn('workflow_call', self.workflow.get('on', self.workflow.get(True)))
        release = self.workflow['jobs']['release']
        self.assertEqual(release['if'], "github.repository == 'object-so/swiftregistry-io' && github.ref_type == 'tag'")
        for job in (release, self.job):
            checkout = next(step for step in job['steps'] if step.get('id') == 'checkout')
            self.assertEqual(checkout['with']['ref'], 'refs/heads/main')
            self.assertTrue(any('test "$(git rev-parse HEAD)" = "$GITHUB_SHA"' in step.get('run', '')
                                for step in job['steps']))

        steps = {step['name']: idx for idx, step in enumerate(release['steps']) if 'name' in step}
        self.assertLess(steps['Verify current main push CI'], steps['Create GitHub Release'])
        self.assertIn('"$(git rev-parse origin/main)" = "$GITHUB_SHA"',
                      release['steps'][steps['Verify current main push CI']]['run'])
        self.assertIn("j['name'] == 'ci-success'",
                      release['steps'][steps['Verify current main push CI']]['run'])

    def test_self_hosted_permissions(self):
        self.assertEqual(self.job['runs-on'], {'group': 'Default', 'labels': ['self-hosted', 'Linux', 'X64', 'pr-ci']})
        self.assertEqual(self.job['permissions']['id-token'], 'write')
        self.assertEqual(self.job['permissions']['packages'], 'write')
        self.assertGreater(self.job['timeout-minutes'], 0)
        for step in self.job['steps']:
            if 'uses' in step:
                self.assertRegex(step['uses'], r'@[a-f0-9]{40}$')

    def test_both_images_sbom_sign_and_verify_before_upload(self):
        script = next(s['run'] for s in self.job['steps'] if s.get('name') == 'Build push sign and verify images with SPDX SBOM')
        for value in ['for component in server web', 'docker push', 'spdx-json=',
                      'cosign sign --yes', 'cosign verify --certificate-github-workflow-ref',
                      '--certificate-identity', 'release-jobs.yml@refs/heads/main',
                      '--certificate-oidc-issuer https://token.actions.githubusercontent.com',
                      'gh release upload', 'trap cleanup EXIT']:
            self.assertIn(value, script)
        self.assertLess(script.index('cosign verify'), script.index('gh release upload'))
        self.assertIn('reference="$repository-$component@$digest"', script)
