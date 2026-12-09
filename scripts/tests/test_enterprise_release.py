"""Enterprise publication must stay on tag-only self-hosted jobs with OIDC verification."""
from pathlib import Path
import os
import subprocess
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
        self.assertLess(steps['Verify checked-out main'], steps['Verify current main push CI'])
        self.assertIn('"$(git rev-parse origin/main)" = "$GITHUB_SHA"',
                      release['steps'][steps['Verify checked-out main']]['run'])
        gate = release['steps'][steps['Verify current main push CI']]
        self.assertRegex(gate['uses'], r'^actions/github-script@[a-f0-9]{40}$')
        self.assertIn("job.name === 'ci-success'", gate['with']['script'])

    def test_release_gate_checks_exact_main_push_and_requires_successful_aggregate(self):
        release = self.workflow['jobs']['release']
        script = next(step['with']['script'] for step in release['steps']
                      if step.get('name') == 'Verify current main push CI')
        check = '''
const assert = require('node:assert/strict');
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const verify = new AsyncFunction('github', 'context', require('node:fs').readFileSync(0, 'utf8'));
const context = { repo: { owner: 'object-so', repo: 'swiftregistry-io' }, sha: 'a'.repeat(40) };
const run = { id: 19, run_attempt: 2, head_sha: context.sha, event: 'push',
              head_branch: 'main', status: 'completed', conclusion: 'success' };
const gate = { name: 'ci-success', conclusion: 'success' };
function github(runs, jobs, total_count = jobs.length) {
  return { rest: { actions: {
    listWorkflowRuns: async query => {
      assert.deepEqual(query, { ...context.repo, workflow_id: 'ci.yml',
        event: 'push', branch: 'main', head_sha: context.sha, per_page: 100 });
      return { data: { workflow_runs: runs } };
    },
    listJobsForWorkflowRunAttempt: async query => {
      assert.deepEqual(query, { ...context.repo, run_id: 19, attempt_number: 2, per_page: 100 });
      return { data: { jobs, total_count } };
    },
  } } };
}
(async () => {
  await verify(github([run], [gate]), context);
  for (const runs of [[], [{ ...run, event: 'pull_request' }],
                      [{ ...run, head_branch: 'develop' }], [{ ...run, conclusion: null }]]) {
    await assert.rejects(verify(github(runs, [gate]), context), /main push CI/);
  }
  for (const jobs of [[], [gate, gate], [{ ...gate, conclusion: 'failure' }]]) {
    await assert.rejects(verify(github([run], jobs), context), /ci-success/);
  }
  await assert.rejects(verify(github([run], [gate], 2), context), /ci-success/);
})().catch(error => { console.error(error); process.exitCode = 1; });
'''
        node = os.environ.get('CI_NODE_BINARY', 'node')
        result = subprocess.run([node, '--eval', check], input=script, text=True,
                                capture_output=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)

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
