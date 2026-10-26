"""Keep runner routing and storage policy enforceable without running a build."""

import copy
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]
FORK_GUARD = "github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository"
POOLS = [
    ["self-hosted", "Linux", "X64", "pr-ci"],
    ["self-hosted", "Linux", "X64", "lilith"],
    ["self-hosted", "Linux", "ARM64"],
]


def policy_errors(workflow):
    errors = []
    jobs = workflow.get("jobs", {})
    if not jobs:
        errors.append("no jobs")
    for name, job in jobs.items():
        if job.get("runs-on") not in POOLS:
            errors.append(f"{name}: runner outside approved pools")
        timeout = str(job.get("timeout-minutes", ""))
        if not timeout.isdigit() or not 1 <= int(timeout) <= 180:
            errors.append(f"{name}: missing or excessive timeout")
        if "pull_request" in workflow.get("on", {}) and FORK_GUARD not in job.get("if", ""):
            errors.append(f"{name}: fork can reach runner")
        for step in job.get("steps", []):
            uses = step.get("uses", "").lower()
            if any(action in uses for action in ["actions/cache", "upload-artifact", "download-artifact"]):
                errors.append(f"{name}: remote cache/artifact action")
            settings = step.get("with", {})
            if settings.get("cache") not in [None, "", "false", False]:
                errors.append(f"{name}: remote setup cache")
            if any("type=gha" in str(value) for value in settings.values()):
                errors.append(f"{name}: GitHub build cache")
            if uses.startswith("actions/setup-node@") and str(settings.get("package-manager-cache", "")).lower() != "false":
                errors.append(f"{name}: implicit package-manager cache")
            if uses.startswith("actions/checkout@") and str(settings.get("persist-credentials", "")).lower() != "false":
                errors.append(f"{name}: persisted checkout credential")
    return errors


class CIPolicyTests(unittest.TestCase):
    def test_cleanup_removes_only_owned_checkout(self):
        with tempfile.TemporaryDirectory() as directory:
            workspace = Path(directory) / "checkout"
            workspace.mkdir()
            sentinel = Path(directory) / "unrelated"
            sentinel.write_text("keep")
            env = dict(os.environ, GITHUB_ACTIONS="true", GITHUB_WORKSPACE=str(workspace))
            command = ["bash", str(ROOT / "scripts/ci-cleanup-workspace.sh")]
            self.assertEqual(subprocess.run(command, env=env).returncode, 64)
            env["CI_CHECKOUT_OWNED"] = "true"
            # python:slim has no Git; checkout falls back to a REST archive without .git.
            (workspace / "generated").write_text("temporary")
            (workspace / "link").symlink_to(sentinel)
            self.assertEqual(subprocess.run(command, env=env).returncode, 0)
            self.assertEqual(list(workspace.iterdir()), [])
            self.assertEqual(sentinel.read_text(), "keep")

    def test_metadata_host_never_executes_repository_scripts(self):
        workflow = yaml.load((ROOT / ".github/workflows/ci.yml").read_text(), Loader=yaml.BaseLoader)
        steps = workflow["jobs"]["changes"]["steps"]
        self.assertEqual(next(step for step in steps if step.get("id") == "checkout")["with"]["fetch-depth"], "0")
        for step in steps:
            self.assertNotIn("scripts/", step.get("run", ""))
            if "uses" in step:
                self.assertTrue(step["uses"].startswith(("actions/checkout@", "dorny/paths-filter@")))

    def test_repository_workflows_follow_policy(self):
        paths = sorted((ROOT / ".github/workflows").glob("*.yml"))
        self.assertGreater(len(paths), 0)
        for path in paths:
            with self.subTest(workflow=path.name):
                self.assertEqual(policy_errors(yaml.load(path.read_text(), Loader=yaml.BaseLoader)), [])

    def fixture(self):
        return {"on": {"pull_request": {}}, "jobs": {"check": {
            "runs-on": POOLS[0], "timeout-minutes": "10", "if": FORK_GUARD,
            "steps": [{"uses": "actions/checkout@fixture", "with": {"persist-credentials": "false"}}],
        }}}

    def test_approved_pool_is_accepted(self):
        self.assertEqual(policy_errors(self.fixture()), [])

    def test_forbidden_runners_are_rejected(self):
        for runner in ["ubuntu-latest", "${{ matrix.runner }}", ["self-hosted", "macOS", "macmini"], ["self-hosted"]]:
            workflow = self.fixture()
            workflow["jobs"]["check"]["runs-on"] = runner
            with self.subTest(runner=runner):
                self.assertIn("check: runner outside approved pools", policy_errors(workflow))

    def test_fork_guard_and_timeout_are_required(self):
        workflow = self.fixture()
        del workflow["jobs"]["check"]["if"]
        del workflow["jobs"]["check"]["timeout-minutes"]
        self.assertEqual(len(policy_errors(workflow)), 2)

    def test_remote_storage_and_credentials_are_rejected(self):
        steps = [
            {"uses": "actions/cache@fixture"},
            {"uses": "actions/upload-artifact@fixture"},
            {"uses": "actions/download-artifact@fixture"},
            {"uses": "actions/setup-node@fixture", "with": {"cache": "pnpm"}},
            {"uses": "docker/build-push-action@fixture", "with": {"cache-to": "type=gha"}},
            {"uses": "actions/checkout@fixture"},
        ]
        for step in steps:
            workflow = copy.deepcopy(self.fixture())
            workflow["jobs"]["check"]["steps"] = [step]
            with self.subTest(step=step):
                self.assertTrue(policy_errors(workflow))


if __name__ == "__main__":
    unittest.main()
