"""Keep runner routing and storage policy enforceable without running a build."""

import copy
import os
import re
import shlex
from pathlib import Path
import subprocess
import tempfile
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]
FORK_GUARD = "github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository"
RELEASE_GUARD = "github.repository == 'object-so/swiftregistry-io' && github.ref_type == 'tag'"
POOLS = [
    ["self-hosted", "Linux", "X64", "pr-ci"],
    ["self-hosted", "Linux", "X64", "light-ci"],
    ["self-hosted", "ARM64"],
]


def default_runner(labels):
    return {"group": "Default", "labels": labels}


def frontend_errors(dockerfile):
    errors = []
    for line in dockerfile.splitlines():
        match = re.match(r"\s*#\s*syntax\s*=\s*(\S+)", line)
        if match and not re.search(r"@sha256:[0-9a-f]{64}$", match[1]):
            errors.append("moving external Dockerfile frontend")
    return errors


def policy_errors(workflow):
    errors = []
    jobs = workflow.get("jobs", {})
    if not jobs:
        errors.append("no jobs")
    for name, job in jobs.items():
        if "uses" in job:
            if (
                job["uses"] != "object-so/swiftregistry-io/.github/workflows/release-jobs.yml@main"
                or job.get("if") != RELEASE_GUARD
                or set(workflow.get("on", {})) != {"push", "workflow_dispatch"}
                or workflow["on"]["push"] != {"tags": ["v*.*.*"]}
                or set(job) != {"uses", "if", "permissions"}
            ):
                errors.append(f"{name}: unapproved reusable workflow call")
            continue
        selection = job.get("runs-on")
        runner = selection.get("labels") if isinstance(selection, dict) else None
        matrix = job.get("strategy", {}).get("matrix", {})
        pinned_x64_matrix = (
            runner == POOLS[0] + ["${{ matrix.runner }}"]
            and matrix.get("runner") == ["sachiel", "tabris"]
            and set(matrix) == {"runner"}
        )
        pinned_x64_host = runner in [POOLS[0] + [host] for host in ("sachiel", "tabris")]
        if selection != default_runner(runner) or (
            runner not in POOLS and not pinned_x64_matrix and not pinned_x64_host
        ):
            errors.append(f"{name}: runner outside approved pools")
        if runner == POOLS[2] and (name not in {"ci-success", "release"} or {"container", "services"} & job.keys()):
            errors.append(f"{name}: ARM64 pool requires a metadata-only job")
        if runner == POOLS[1] and (
            name not in {"lint", "mcp"}
            or job.get("container", {}).get("options") != "--cpus=2 --memory=2g"
            or job.get("services")
            or not str(job.get("timeout-minutes", "")).isdigit()
            or int(job["timeout-minutes"]) > 30
        ):
            errors.append(f"{name}: light pool requires a bounded lightweight job")
        timeout = str(job.get("timeout-minutes", ""))
        if not timeout.isdigit() or not 1 <= int(timeout) <= 180:
            errors.append(f"{name}: missing or excessive timeout")
        if "pull_request" in workflow.get("on", {}) and FORK_GUARD not in job.get("if", ""):
            errors.append(f"{name}: fork can reach runner")
        for service_name, mount in {
            "redis": "/data:rw,nosuid,nodev,noexec,size=64m",
            "postgres": "/var/lib/postgresql/data:rw,nosuid,nodev,noexec,size=2g",
        }.items():
            service = job.get("services", {}).get(service_name)
            if service is None:
                continue
            try:
                options = shlex.split(str(service.get("options", "")))
            except ValueError:
                errors.append(f"{name}/{service_name}: persistent or unbounded service data")
                continue
            mounts = [value for flag, value in zip(options, options[1:]) if flag == "--tmpfs"]
            persistent = service.get("volumes") or any(
                option.split("=", 1)[0] in ("--volume", "--mount", "--volumes-from") or option.startswith("-v")
                for option in options
            )
            if mounts != [mount] or sum(option.split("=", 1)[0] == "--tmpfs" for option in options) != 1 or persistent:
                errors.append(f"{name}/{service_name}: persistent or unbounded service data")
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


def ci_success_gate(**results):
    workflow = yaml.safe_load((ROOT / ".github/workflows/ci.yml").read_text())
    step = next(s for s in workflow["jobs"]["ci-success"]["steps"] if s["name"].startswith("Require the jobs"))
    env = dict.fromkeys(step["env"], "skipped")
    env.update(CHANGED_SERVER="false", CHANGED_WEB="false", CHANGED_MCP="false", RESULT_CHANGES="success", RESULT_LINT="success")
    env.update(results)
    return subprocess.run(["bash", "-euo", "pipefail", "-c", step["run"]], env=env, capture_output=True, text=True).returncode


class CISuccessGateTests(unittest.TestCase):
    def test_docs_only_needs_changes_and_lint(self):
        self.assertEqual(ci_success_gate(), 0)

    def test_skipped_lint_or_changes_fails(self):
        self.assertNotEqual(ci_success_gate(RESULT_LINT="skipped"), 0)
        self.assertNotEqual(ci_success_gate(RESULT_CHANGES="skipped"), 0)

    def test_selected_job_must_succeed(self):
        for changed, result in [("CHANGED_SERVER", "RESULT_SERVER"), ("CHANGED_WEB", "RESULT_WEB"), ("CHANGED_MCP", "RESULT_MCP")]:
            self.assertNotEqual(ci_success_gate(**{changed: "true"}), 0, result)
            self.assertNotEqual(ci_success_gate(**{changed: "true", result: "success"}), 0, result)

    def test_all_selected_success_passes(self):
        self.assertEqual(ci_success_gate(CHANGED_SERVER="true", RESULT_SERVER="success", RESULT_DOCKER="success", RESULT_SCAN="success"), 0)
        self.assertEqual(ci_success_gate(CHANGED_MCP="true", RESULT_MCP="success", RESULT_SCAN="success"), 0)


class CIPolicyTests(unittest.TestCase):
    def test_swiftformat_timeout_marker_is_portable_and_survives_pipefail(self):
        workflow = yaml.safe_load((ROOT / ".github/workflows/ci.yml").read_text())
        format_steps = workflow["jobs"]["server"]["steps"]
        script = next(step["run"] for step in format_steps if "timed_out=0" in step.get("run", ""))
        syntax = subprocess.run(["sh", "-n"], input=script, text=True, capture_output=True, timeout=5)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        condition = next(line.strip() for line in script.splitlines() if "rule timed out" in line and line.strip().startswith("if "))
        large_diagnostic = b"rule timed out\n" + b"x" * (2 * 1024 * 1024)
        for shell in (("sh", "-eu"), ("bash", "-euo", "pipefail")):
            for status, diagnostic, expected in ((70, large_diagnostic, 0), (70, b"other failure", 1), (1, large_diagnostic, 1)):
                with self.subTest(shell=shell[0], status=status, expected=expected):
                    command = f"out=$(cat)\nrc={status}\n" + condition + " exit 0; fi\nexit 1"
                    result = subprocess.run([*shell, "-c", command], input=diagnostic, capture_output=True, timeout=5)
                    self.assertEqual(result.returncode, expected, result.stderr)

    def test_publication_api_preflight_uses_x64_and_rejects_nonmain(self):
        workflow = yaml.load((ROOT / ".github/workflows/minio-artifact.yml").read_text(), Loader=yaml.BaseLoader)
        job = workflow["jobs"]["publish-preflight"]
        self.assertEqual(job["runs-on"], default_runner(POOLS[0]))
        self.assertNotIn("github.ref == 'refs/heads/main'", job["if"])
        self.assertIn("context.ref !== 'refs/heads/main'", job["steps"][0]["with"]["script"])
        self.assertIn("github.event_name == 'workflow_dispatch'", job["if"])
        self.assertIn("inputs.publish", job["if"])
        self.assertEqual(job["timeout-minutes"], "5")
        self.assertTrue(all(step.get("uses", "").startswith("actions/github-script@") for step in job["steps"]))

    def test_lightweight_jobs_share_only_the_bounded_light_pool(self):
        workflow = yaml.load((ROOT / ".github/workflows/ci.yml").read_text(), Loader=yaml.BaseLoader)
        for name in ("lint", "mcp"):
            job = workflow["jobs"][name]
            self.assertEqual(job["runs-on"], default_runner(POOLS[1]))
            self.assertEqual(job["container"]["options"], "--cpus=2 --memory=2g")
        for name in ("server", "web", "docker-build", "vulnerability-scan"):
            self.assertEqual(workflow["jobs"][name]["runs-on"], default_runner(POOLS[0]))

    def test_light_pool_rejects_heavy_or_unbounded_jobs(self):
        workflow = self.fixture()
        job = workflow["jobs"].pop("check")
        workflow["jobs"]["lint"] = job
        job["runs-on"] = default_runner(POOLS[1])
        job["container"] = {"options": "--cpus=2 --memory=2g"}
        self.assertEqual(policy_errors(workflow), [])
        for change in ("heavy", "memory", "timeout", "services"):
            candidate = copy.deepcopy(workflow)
            bounded = candidate["jobs"]["lint"]
            if change == "heavy":
                candidate["jobs"]["server"] = candidate["jobs"].pop("lint")
            elif change == "memory":
                bounded["container"]["options"] = "--cpus=2 --memory=6g"
            elif change == "timeout":
                bounded["timeout-minutes"] = "31"
            else:
                bounded["services"] = {"extra": {"image": "fixture"}}
            with self.subTest(change=change):
                self.assertTrue(policy_errors(candidate))

    def test_builder_uses_bounded_host_cpu_share_and_keeps_memory_limit(self):
        workflow = yaml.load((ROOT / ".github/workflows/ci.yml").read_text(), Loader=yaml.BaseLoader)
        command = next(step["run"] for step in workflow["jobs"]["docker-build"]["steps"]
                       if step.get("name") == "Create disposable build cache")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, script in {
                "nproc": "#!/bin/sh\nprintf '%s\\n' \"$AVAILABLE_CPUS\"\n",
                "docker": "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$DOCKER_ARGUMENTS\"\n",
            }.items():
                path = root / name
                path.write_text(script)
                path.chmod(0o700)
            arguments = root / "arguments"
            for cpus, expected in [("1", "75000"), ("2", "150000"), ("4", "300000"), ("8", "600000"), ("0", None), ("invalid", None)]:
                with self.subTest(cpus=cpus):
                    arguments.unlink(missing_ok=True)
                    env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"], AVAILABLE_CPUS=cpus,
                               DOCKER_ARGUMENTS=str(arguments), CI_BUILDER="owned-builder-fixture")
                    result = subprocess.run(["bash", "-euo", "pipefail", "-c", command], env=env, capture_output=True)
                    if expected is None:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertFalse(arguments.exists())
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        flags = arguments.read_text().splitlines()
                        self.assertIn("cpu-quota=" + expected, flags)
                        self.assertIn("memory=6g", flags)
                        self.assertIn("cpu-period=100000", flags)

    def test_scan_and_runtime_validation_are_required_before_cleanup(self):
        workflow = yaml.load((ROOT / ".github/workflows/ci.yml").read_text(), Loader=yaml.BaseLoader)
        jobs = workflow["jobs"]
        self.assertIn("vulnerability-scan", jobs["ci-success"]["needs"])
        self.assertIn("vulnerability-scan", jobs["docker-build"]["needs"])
        lock_steps = jobs["vulnerability-scan"]["steps"]
        self.assertTrue(any(step.get("run") == "python3 scripts/ci-vulnerability-scan.py locks" for step in lock_steps))
        steps = jobs["docker-build"]["steps"]
        commands = [step.get("run", "") for step in steps]
        runtime = commands.index("python3 scripts/ci-web-runtime.py")
        scanner = commands.index("python3 scripts/ci-vulnerability-scan.py images")
        cleanup = commands.index("python3 scripts/ci-docker-resources.py current")
        self.assertLess(runtime, scanner)
        self.assertLess(scanner, cleanup)
        self.assertIn("always()", steps[cleanup]["if"])

    def test_server_resolution_cannot_silently_change_the_scanned_lock(self):
        source = (ROOT / "infra/docker/server.Dockerfile").read_text()
        self.assertIn("COPY scripts/ci-verify-swift-lock.swift /tmp/ci-verify-swift-lock.swift", source)
        command = next(line[4:] for line in source.splitlines() if line.startswith("RUN swift /tmp/ci-verify-swift-lock.swift"))
        self.assertEqual([shlex.split(part) for part in command.split(" && ")], [
            ["swift", "/tmp/ci-verify-swift-lock.swift", "--self-test"],
            ["cp", "Package.resolved", ".source-Package.resolved"],
            ["swift", "package", "resolve"],
            ["swift", "/tmp/ci-verify-swift-lock.swift", ".source-Package.resolved", "Package.resolved"],
        ])
        self.assertEqual(source.count("swift build --force-resolved-versions"), 3)

    def test_external_frontends_are_pinned(self):
        for path in (ROOT / "infra/docker").glob("*.Dockerfile"):
            with self.subTest(path=path.name):
                self.assertEqual(frontend_errors(path.read_text()), [])

    def test_moving_frontend_is_rejected(self):
        self.assertTrue(frontend_errors("# syntax=docker/dockerfile:1\nFROM scratch\n"))
        self.assertEqual(frontend_errors("# syntax=docker/dockerfile:1@sha256:" + "a" * 64), [])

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
        job = workflow["jobs"]["changes"]
        self.assertEqual(job["runs-on"], default_runner(POOLS[0]))
        self.assertEqual(job["timeout-minutes"], "10")
        self.assertEqual(workflow["jobs"]["ci-success"]["runs-on"], default_runner(POOLS[2]))
        steps = job["steps"]
        self.assertEqual(next(step for step in steps if step.get("id") == "checkout")["with"]["fetch-depth"], "0")
        for step in steps:
            self.assertNotIn("scripts/", step.get("run", ""))
            if "uses" in step:
                self.assertTrue(step["uses"].startswith(("actions/checkout@", "dorny/paths-filter@")))

    def test_changes_checkout_is_run_scoped_and_cleanup_preserves_other_work(self):
        workflow = yaml.load((ROOT / ".github/workflows/ci.yml").read_text(), Loader=yaml.BaseLoader)
        job = workflow["jobs"]["changes"]
        name = ".ci-changes-12345-2"
        inputs = {step["id"]: step for step in job["steps"] if "id" in step}
        cleanup = next(step for step in job["steps"] if step.get("name") == "Remove owned changes checkout")
        self.assertEqual(job["env"]["CI_CHANGES_CHECKOUT"], "${{ format('.ci-changes-{0}-{1}', github.run_id, github.run_attempt) }}")
        self.assertEqual(inputs["checkout"]["with"]["path"], "${{ env.CI_CHANGES_CHECKOUT }}")
        self.assertEqual(inputs["filter"]["with"]["working-directory"], "${{ env.CI_CHANGES_CHECKOUT }}")
        self.assertEqual(cleanup["if"], "${{ always() && steps.prepare_checkout.outcome == 'success' }}")
        with tempfile.TemporaryDirectory() as directory:
            workspace = Path(directory).resolve()
            previous = workspace / ".git"
            previous.mkdir()
            prior = previous / "FETCH_HEAD"
            prior.write_text("existing checkout\n")
            env = dict(os.environ, GITHUB_WORKSPACE=str(workspace), CI_CHANGES_CHECKOUT=name)
            def run(step, **updates):
                return subprocess.run(["bash", "-euo", "pipefail", "-c", step["run"]],
                                      env={**env, **updates}, capture_output=True, timeout=10)
            self.assertEqual(run(inputs["prepare_checkout"]).returncode, 0)
            self.assertNotEqual(run(inputs["prepare_checkout"]).returncode, 0)
            checkout = workspace / name
            (checkout / "partial").write_text("interrupted checkout\n")
            self.assertEqual(run(cleanup).returncode, 0)
            self.assertFalse(checkout.exists())
            self.assertEqual(prior.read_text(), "existing checkout\n")
            self.assertNotEqual(run(cleanup, CI_CHANGES_CHECKOUT=".git").returncode, 0)
            checkout.symlink_to(previous, target_is_directory=True)
            self.assertNotEqual(run(cleanup).returncode, 0)
            self.assertEqual(prior.read_text(), "existing checkout\n")

    def test_arm64_metadata_accepts_both_oses_only_for_the_two_lightweight_jobs(self):
        labels = ["self-hosted", "ARM64"]
        for filename, name in (("ci.yml", "ci-success"), ("release-jobs.yml", "release")):
            workflow = yaml.load((ROOT / ".github/workflows" / filename).read_text(), Loader=yaml.BaseLoader)
            self.assertEqual(workflow["jobs"][name]["runs-on"], default_runner(labels))
            for addition in ({"container": {"image": "fixture"}}, {"services": {"db": {}}}):
                changed = copy.deepcopy(workflow)
                changed["jobs"][name].update(addition)
                self.assertIn(f"{name}: ARM64 pool requires a metadata-only job", policy_errors(changed))
        workflow = self.fixture()
        workflow["jobs"]["check"]["runs-on"] = default_runner(labels)
        self.assertIn("check: ARM64 pool requires a metadata-only job", policy_errors(workflow))

    def test_repository_workflows_follow_policy(self):
        paths = sorted((ROOT / ".github/workflows").glob("*.yml"))
        self.assertGreater(len(paths), 0)
        for path in paths:
            with self.subTest(workflow=path.name):
                self.assertEqual(policy_errors(yaml.load(path.read_text(), Loader=yaml.BaseLoader)), [])

    def test_each_push_has_its_own_queue_and_pull_requests_keep_latest_only(self):
        workflow = yaml.load((ROOT / ".github/workflows/ci.yml").read_text(), Loader=yaml.BaseLoader)
        self.assertEqual(workflow["concurrency"], {
            "group": "ci-${{ github.workflow }}-${{ github.ref }}-${{ github.event_name == 'pull_request' && 'pr' || github.run_id }}",
            "cancel-in-progress": "${{ github.event_name == 'pull_request' }}",
        })

    def fixture(self):
        return {"on": {"pull_request": {}}, "jobs": {"check": {
            "runs-on": default_runner(POOLS[0]), "timeout-minutes": "10", "if": FORK_GUARD,
            "steps": [{"uses": "actions/checkout@fixture", "with": {"persist-credentials": "false"}}],
        }}}

    def test_reusable_release_call_requires_main_and_repository_tag(self):
        workflow = yaml.load((ROOT / ".github/workflows/release.yml").read_text(), Loader=yaml.BaseLoader)
        self.assertEqual(policy_errors(workflow), [])
        for field, value in [
            ("uses", "object-so/swiftregistry-io/.github/workflows/release-jobs.yml@develop"),
            ("uses", "object-so/swiftregistry-io/.github/workflows/release-jobs.yml@refs/heads/main"),
            ("if", "always()"),
            ("if", "github.ref_type == 'tag'"),
        ]:
            with self.subTest(field=field):
                modified = copy.deepcopy(workflow)
                modified["jobs"]["publish"][field] = value
                self.assertIn("publish: unapproved reusable workflow call", policy_errors(modified))
        workflow["on"]["pull_request_target"] = {}
        self.assertIn("publish: unapproved reusable workflow call", policy_errors(workflow))

    def test_reusable_release_jobs_require_repository_tag_before_runner_assignment(self):
        workflow = yaml.load((ROOT / ".github/workflows/release-jobs.yml").read_text(), Loader=yaml.BaseLoader)
        self.assertEqual(set(workflow["on"]), {"workflow_call"})
        self.assertEqual(set(workflow["jobs"]), {"release", "enterprise-images"})
        for name, job in workflow["jobs"].items():
            with self.subTest(job=name):
                self.assertEqual(job.get("if"), RELEASE_GUARD)

    def test_approved_pool_is_accepted(self):
        self.assertEqual(policy_errors(self.fixture()), [])

    def test_bounded_ephemeral_service_data_is_accepted(self):
        for name, mount in [
            ("redis", "/data:rw,nosuid,nodev,noexec,size=64m"),
            ("postgres", "/var/lib/postgresql/data:rw,nosuid,nodev,noexec,size=2g"),
        ]:
            with self.subTest(service=name):
                workflow = self.fixture()
                workflow["jobs"]["check"]["services"] = {name: {"options": "--tmpfs " + mount}}
                self.assertEqual(policy_errors(workflow), [])

    def test_persistent_or_unbounded_service_data_is_rejected(self):
        for name, path, size in [("redis", "/data", "64m"), ("postgres", "/var/lib/postgresql/data", "2g")]:
            valid = f"--tmpfs {path}:rw,nosuid,nodev,noexec,size={size}"
            for service in [
                {"options": ""},
                {"options": "--tmpfs " + path},
                {"options": valid.replace("size=" + size, "size=0")},
                {"options": valid.replace("size=" + size, "size=4g")},
                {"options": valid.replace(path, "/wrong-path")},
                {"options": valid.replace(",noexec", "")},
                {"options": valid, "volumes": ["retained:" + path]},
                {"options": valid + " --volume=retained:" + path},
                {"options": "--tmpfs '"},
            ]:
                with self.subTest(service=name, configuration=service):
                    workflow = self.fixture()
                    workflow["jobs"]["check"]["services"] = {name: service}
                    self.assertIn("check/" + name + ": persistent or unbounded service data", policy_errors(workflow))

    def test_x64_host_affinity_only_accepts_the_two_approved_hosts(self):
        for host in ("sachiel", "tabris"):
            workflow = self.fixture()
            workflow["jobs"]["check"]["runs-on"] = default_runner(POOLS[0] + [host])
            self.assertEqual(policy_errors(workflow), [])

    def test_x64_matrix_only_accepts_the_two_approved_hosts(self):
        workflow = self.fixture()
        job = workflow["jobs"]["check"]
        job["runs-on"] = default_runner(POOLS[0] + ["${{ matrix.runner }}"])
        job["strategy"] = {"matrix": {"runner": ["sachiel", "tabris"]}}
        self.assertEqual(policy_errors(workflow), [])
        for matrix in [{"runner": ["macmini"]}, {"runner": ["sachiel", "tabris"], "include": [{"runner": "macmini"}]}]:
            job["strategy"]["matrix"] = matrix
            self.assertIn("check: runner outside approved pools", policy_errors(workflow))

    def test_forbidden_runners_are_rejected(self):
        for runner in [
            "ubuntu-latest",
            "${{ matrix.runner }}",
            POOLS[0],
            {"labels": POOLS[0]},
            {"group": "swiftregistry-public-ci", "labels": POOLS[0]},
            {"group": "Default"},
            default_runner(["self-hosted", "macOS", "macmini"]),
            default_runner(["self-hosted"]),
            default_runner(["self-hosted", "Linux", "X64", "lilith"]),
            default_runner(POOLS[0] + ["macmini"]),
        ]:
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
