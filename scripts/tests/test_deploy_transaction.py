"""Deployment orchestration contract; external Git/Docker/GitHub are fixture doubles."""

import json
import hashlib
from contextlib import contextmanager
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


MOCK = r'''import json, os, pathlib, sys, signal
root = pathlib.Path(__file__).resolve().parent.parent
state_file = root / "state.json"
state = json.loads(state_file.read_text())
tool, args = pathlib.Path(sys.argv[0]).name, sys.argv[1:]
if tool == "smoke-prod.sh": tool = "smoke"
state["calls"].append([tool, args])
def save(): state_file.write_text(json.dumps(state))
def result(value="", code=0):
    save()
    if value: print(value)
    sys.exit(code)
if tool == "mv":
    checkpoint = args[-1].endswith("/.deployment")
    if checkpoint and state.get("checkpoint_signal") == "before":
        save(); os.kill(os.getppid(), signal.SIGTERM); result(code=1)
    try:
        os.replace(args[-2], args[-1]); code = 0
    except OSError:
        code = 1
    if checkpoint and code == 0 and state.get("checkpoint_signal") == "after":
        save(); os.kill(os.getppid(), signal.SIGTERM)
    result(code=code)
if tool == "git":
    if "status" in args: result(state.get("dirty", ""), state.get("status_exit", 0))
    if "rev-parse" in args:
        result(state["head"] if args[-1] in ["HEAD", "HEAD^{commit}"] else state["target"])
    if "checkout" in args or "switch" in args:
        state["head"] = args[-1]
        if state.get("remove_checkout_scripts"):
            for name in ["deploy-prod.sh", "smoke-prod.sh"]:
                (root / "workspace/scripts" / name).unlink(missing_ok=True)
        if args[-1] == "b" * 40 and state.get("replace_on_rollback_checkout"):
            state["lock_id"] = "replacement-lock-id"
    result()
if tool == "gh":
    value = state.get("ci", "1\tcompleted\tsuccess") if any("/attempts/" in a for a in args) else state.get("run_ci", "11\t1\tcompleted\tsuccess\t" + state["target"])
    result(value, state.get("ci_exit", 0))
if tool == "smoke":
    state["smoke_lock"] = state.get("lock", False)
    state["smoke_artifact_host"] = os.environ.get("ARTIFACT_HOST")
    state["smoke_record"] = (root / "env/secrets/.deployment").read_text()
    state["smoke_old_files"] = all(pathlib.Path(p).exists() for p in state["old_files"])
    result(code=state.get("smoke_exit", 0))
if tool != "docker": result(code=90)
if args[:2] == ["context", "inspect"]: result("unix:///fixture/docker.sock")
if args[:1] == ["info"]:
    result("[]" if "SecurityOptions" in " ".join(args) else "fixture-daemon")
if args[:1] in [["ps"], ["images"]]: result()
if args[:1] == ["run"]:
    if state.get("lock"): result(code=1)
    state["lock"] = True
    state["lock_id"] = "fixture-lock-id"
    result("fixture-lock-id")
if args[:1] == ["inspect"]: result(state.get("lock_id", "fixture-lock-id") + " true" if state.get("lock") else "")
if args[:1] == ["rm"]:
    if state.get("lock_rm_exit"): result(code=1)
    if args[-1] == state.get("lock_id", "fixture-lock-id"): state["lock"] = False
    result()
if args[:1] != ["compose"]: result(code=91)
if "config" in args: result("postgres:fixture")
if "secrets-init" in args:
    if state.get("secrets_init_exit"): result(code=1)
    staging = pathlib.Path(os.environ["SECRETS_DIR"]) / ".staging"
    for name in state["secret_names"]:
        (staging / name).write_text(("new-fixture-" if state.get("rotate") else "old-fixture-") + name)
        (staging / name).chmod(0o444)
    result()
if "up" in args:
    state.setdefault("up_commits", []).append(state["head"])
    state["running"] = state["head"]
    state["up_lock"] = state.get("lock", False)
    if state["head"] == state["target"]:
        if state.get("lose_lock"): state["lock"] = False
        if state.get("replace_lock"): state["lock_id"] = "replacement-lock-id"
    elif state.get("replace_on_rollback_up"): state["lock_id"] = "replacement-lock-id"
    state["up_secret_files"] = sorted(v for k,v in os.environ.items() if k.startswith("SECRET_FILE_"))
    result(code=state.get("up_exit", 0) if state["head"] == state["target"] else 0)
if "validate" in args: result(code=state.get("validate_exit", 0))
if "exec" in args or "caddy" in args: result()
result(code=92)
'''


class DeployTransactionTests(unittest.TestCase):
    @contextmanager
    def fixture(self, **overrides):
        with tempfile.TemporaryDirectory(prefix="deploy-contract-") as directory:
            root = Path(directory).resolve()
            workspace = root / "workspace"
            checkout_scripts = workspace / "scripts"
            checkout_scripts.mkdir(parents=True)
            scripts = root / "controller/scripts"
            scripts.mkdir(parents=True)
            source = Path(__file__).resolve().parents[1] / "deploy-prod.sh"
            shutil.copy2(source, checkout_scripts / "deploy-prod.sh")
            shutil.copy2(source, scripts / "deploy-prod.sh")
            (workspace / "docker-compose.prod.yml").write_text("services: {}\n")
            binary = root / "bin"
            binary.mkdir()
            for tool in ["docker", "git", "gh", "smoke", "mv"]:
                path = binary / tool
                path.write_text(f"#!{sys.executable}\n" + MOCK)
                path.chmod(0o755)
            (scripts / "smoke-prod.sh").symlink_to(binary / "smoke")
            (checkout_scripts / "smoke-prod.sh").symlink_to(binary / "smoke")
            environment = root / "env"
            secrets = environment / "secrets"
            secrets.mkdir(parents=True, mode=0o700)
            names = ["postgres_password", "minio_root_user", "minio_root_password",
                     "s3_access_key_id", "s3_secret_access_key", "token_hash_pepper", "database_url"]
            key = b"e" * 64
            (secrets / ".rev_key").write_bytes(key)
            (secrets / ".rev_key").chmod(0o600)
            old_files = []
            for name in names:
                value = "old-fixture-" + name
                fingerprint = hashlib.sha256((hashlib.sha256(key).hexdigest() + "\n" +
                                               hashlib.sha256(value.encode()).hexdigest() + "\n").encode()).hexdigest()[:16]
                path = secrets / (name + "." + fingerprint)
                path.write_text(value)
                path.chmod(0o444)
                old_files.append(str(path))
            previous, target = "b" * 40, "a" * 40
            old_record = previous + "\n" + "\n".join(old_files) + "\n"
            (secrets / ".deployment").write_text(old_record)
            (secrets / ".deployment").chmod(0o600)
            (secrets / ".deployed").write_text("\n".join(old_files) + "\n")
            env_file = environment / "prod.env"
            env_file.write_text("\n".join([
                "POSTGRES_PASSWORD=fixture-postgres", "MINIO_ROOT_USER=fixture-root",
                "MINIO_ROOT_PASSWORD=fixture-root-password", "S3_ACCESS_KEY_ID=fixture-api",
                "S3_SECRET_ACCESS_KEY=fixture-api-password", "TOKEN_HASH_PEPPER=fixture-pepper",
                "ACME_EMAIL=ops@swiftregistry.io", "PUBLIC_HOST=fixture.invalid",
                "APP_HOST=app.fixture.invalid", "REGISTRY_HOST=registry.fixture.invalid",
                "ARTIFACT_HOST=artifact.fixture.invalid",
                "REDIRECT_HOSTS=www.fixture.invalid", "ACME_CA=https://acme.fixture.invalid",
            ]) + "\n")
            env_file.chmod(0o600)
            state_file = root / "state.json"
            state = {"head": "c" * 40, "target": target, "running": previous,
                     "old_files": old_files, "secret_names": names, "calls": []}
            state.update(overrides)
            state_file.write_text(json.dumps(state))
            yield root, workspace, scripts, binary, env_file, secrets, state_file, old_record, state["target"]

    def run_deploy(self, fixture, command=("deploy", "v0.13.0")):
        root, workspace, scripts, binary, env_file, *_ = fixture
        return subprocess.run(
            ["bash", str(scripts / "deploy-prod.sh"), *command],
            cwd=workspace, text=True, capture_output=True,
            env={"PATH": str(binary) + ":" + os.environ["PATH"],
                 "HOME": str(root), "PROD_ENV_FILE": str(env_file),
                 "DEPLOY_REPO_ROOT": str(workspace),
                 "DOCKER_HOST": "unix:///fixture/docker.sock"},
        )

    def test_controller_survives_checkout_and_a_second_deployment(self):
        with self.fixture(remove_checkout_scripts=True) as fixture:
            for _ in range(2):
                result = self.run_deploy(fixture)
                self.assertEqual(result.returncode, 0, result.stderr)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["up_commits"], [fixture[8], fixture[8]])
            self.assertEqual(len([c for c in state["calls"] if c[0] == "smoke"]), 2)

    def test_mutable_checkout_controller_is_rejected_before_stack_change(self):
        with self.fixture() as fixture:
            root, workspace, _, binary, env_file, *_ = fixture
            result = subprocess.run(
                ["bash", str(workspace / "scripts/deploy-prod.sh"), "deploy", "v0.13.0"],
                env=dict(os.environ, PATH=str(binary) + ":" + os.environ["PATH"],
                         HOME=str(root), PROD_ENV_FILE=str(env_file),
                         DEPLOY_REPO_ROOT=str(workspace)),
                text=True, capture_output=True, timeout=10)
            self.assertNotEqual(result.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertFalse(state.get("up_commits"))
            self.assertFalse(any(c[0] == "git" and "checkout" in c[1] for c in state["calls"]))

    def test_rollback_uses_controller_after_checkout_scripts_disappear(self):
        with self.fixture(remove_checkout_scripts=True, smoke_exit=1) as fixture:
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["up_commits"], [fixture[8], "b" * 40])
            self.assertEqual(len([c for c in state["calls"] if c[0] == "smoke"]), 2)
            self.assertEqual((fixture[5] / ".deployment").read_text(), fixture[7])

    def test_fixture_executables_use_active_python_interpreter(self):
        with self.fixture() as fixture:
            executable = fixture[3] / "git"
            self.assertEqual(executable.read_text().splitlines()[0], f"#!{sys.executable}")
            process = subprocess.run([str(executable), "status"], capture_output=True, text=True)
            self.assertEqual(process.returncode, 0, process.stderr)

    def test_clean_environment_keeps_the_selected_docker_executable(self):
        with self.fixture() as fixture:
            alternate = fixture[0] / "alternate"
            alternate.mkdir()
            marker = fixture[0] / "wrong-docker-used"
            docker = alternate / "docker"
            docker.write_text(f"#!/bin/sh\ntouch '{marker}'\nexit 90\n")
            docker.chmod(0o755)
            environment = fixture[3] / "env"
            environment.write_text(f"#!{sys.executable}\n" +
                "import os, sys\n" +
                f"prefix = {str(alternate)!r}\n" +
                "args = [\"PATH=\" + prefix + \":\" + a[5:] if a.startswith(\"PATH=\") else a for a in sys.argv[1:]]\n" +
                "os.execv(\"/usr/bin/env\", [\"env\"] + args)\n")
            environment.chmod(0o755)
            process = self.run_deploy(fixture)
            self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
            self.assertFalse(marker.exists())

    def test_success_records_release_only_after_smoke_while_lock_is_held(self):
        with self.fixture() as fixture:
            *_, secrets, state_file, old_record, target = fixture
            process = self.run_deploy(fixture)
            self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
            state = json.loads(state_file.read_text())
            self.assertEqual(state["running"], target)
            self.assertTrue(state["up_lock"])
            self.assertTrue(state["smoke_lock"])
            self.assertEqual(state["smoke_artifact_host"], "artifact.fixture.invalid")
            self.assertEqual(state["smoke_record"], old_record)
            self.assertTrue(state["smoke_old_files"])
            self.assertEqual((secrets / ".deployment").read_text().splitlines()[0], target)
            self.assertFalse(state["lock"])


    def test_dirty_worktree_and_failed_status_query_stop_before_checkout(self):
        for overrides in [{"dirty": " M source.swift"}, {"dirty": "?? untracked"}, {"status_exit": 1}]:
            with self.subTest(overrides=overrides), self.fixture(**overrides) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["head"], "c" * 40)
                self.assertNotIn("up_lock", state)
                self.assertFalse(state.get("lock", False))

    def test_failed_or_missing_ci_and_query_error_stop_before_checkout(self):
        for overrides in [{"ci": "failure"}, {"ci": ""}, {"ci_exit": 1},
                          {"ci": "1\tcompleted\tsuccess\n99\tcompleted\tfailure"},
                          {"ci": "1\tcompleted\tsuccess\n99\tin_progress\t"},
                          {"run_ci": ""}, {"run_ci": "11\t1\tcompleted\tsuccess\t" + "d" * 40},
                          {"run_ci": "11\t1\tin_progress\t\t" + "a" * 40}]:
            with self.subTest(overrides=overrides), self.fixture(**overrides) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["head"], "c" * 40)
                self.assertNotIn("up_lock", state)

    def test_up_or_smoke_failure_restores_recorded_commit_and_secrets(self):
        for overrides in [{"up_exit": 1}, {"smoke_exit": 1}]:
            with self.subTest(overrides=overrides), self.fixture(**overrides) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["running"], "b" * 40)
                self.assertEqual(state["head"], "b" * 40)
                self.assertEqual(state["up_secret_files"], sorted(state["old_files"]))
                self.assertEqual((fixture[5] / ".deployment").read_text(), fixture[7])
                self.assertTrue(all(Path(p).exists() for p in state["old_files"]))
                self.assertFalse(state["lock"])

    def test_code_and_secret_rotation_are_not_combined(self):
        with self.fixture(rotate=True) as fixture:
            process = self.run_deploy(fixture)
            self.assertNotEqual(process.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertNotIn(fixture[8], state.get("up_commits", []))
            self.assertEqual((fixture[5] / ".deployment").read_text(), fixture[7])

    def test_preflight_failure_does_not_restart_running_stack(self):
        for overrides in [{"validate_exit": 1}, {"secrets_init_exit": 1}, {"rotate": True}]:
            with self.subTest(overrides=overrides), self.fixture(**overrides) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["running"], "b" * 40)
                self.assertNotIn("up_commits", state)
                self.assertFalse(any(tool == "docker" and "exec" in args for tool, args in state["calls"]))
                self.assertEqual((fixture[5] / ".deployment").read_text(), fixture[7])
                self.assertFalse(state["lock"])

    def test_secret_only_deploy_preserves_old_revision_until_smoke(self):
        with self.fixture(rotate=True, target="b" * 40) as fixture:
            process = self.run_deploy(fixture)
            self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
            state = json.loads(fixture[6].read_text())
            self.assertTrue(state["smoke_old_files"])
            self.assertEqual(state["smoke_record"], fixture[7])
            self.assertFalse(any(Path(p).exists() for p in state["old_files"]))
            self.assertEqual((fixture[5] / ".deployment").read_text().splitlines()[1:], (fixture[5] / ".deployed").read_text().splitlines())

    def test_secret_path_changes_recreate_consumers_on_deploy_and_rollback(self):
        for rotate, smoke_exit in [(False, 0), (True, 0), (True, 1)]:
            with self.subTest(rotate=rotate, smoke_exit=smoke_exit), self.fixture(
                rotate=rotate, target=("b" if rotate else "a") * 40, smoke_exit=smoke_exit
            ) as fixture:
                process = self.run_deploy(fixture)
                self.assertEqual(process.returncode == 0, smoke_exit == 0)
                state = json.loads(fixture[6].read_text())
                starts = [args for tool, args in state["calls"]
                          if tool == "docker" and "compose" in args and "up" in args]
                self.assertEqual(len(starts), 2 if smoke_exit else 1)
                self.assertTrue(all(("--force-recreate" in args) == rotate for args in starts))

    def test_secret_path_changes_recreate_consumers_on_up(self):
        for rotate in [False, True]:
            with self.subTest(rotate=rotate), self.fixture(rotate=rotate) as fixture:
                process = self.run_deploy(fixture, command=("up",))
                self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
                state = json.loads(fixture[6].read_text())
                starts = [args for tool, args in state["calls"]
                          if tool == "docker" and "compose" in args and "up" in args]
                self.assertEqual(len(starts), 1)
                self.assertEqual("--force-recreate" in starts[0], rotate)

    def test_lost_lock_stops_followup_mutation_and_does_not_rollback_other_owner(self):
        for overrides in [{"lose_lock": True}, {"replace_lock": True}]:
            with self.subTest(overrides=overrides), self.fixture(**overrides) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["up_commits"], [fixture[8]])
                self.assertFalse(any(tool == "docker" and "exec" in args for tool, args in state["calls"]))
                self.assertEqual((fixture[5] / ".deployment").read_text(), fixture[7])
                if overrides.get("replace_lock"): self.assertTrue(state["lock"])

    def test_signal_at_checkpoint_rename_keeps_runtime_and_record_consistent(self):
        for position in ["before", "after"]:
            with self.subTest(position=position), self.fixture(checkpoint_signal=position) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                recorded = (fixture[5] / ".deployment").read_text().splitlines()[0]
                self.assertEqual(state["running"], recorded)
                self.assertEqual(recorded, fixture[8] if position == "after" else "b" * 40)
                self.assertFalse(state["lock"])

    def test_rollback_stops_after_its_lock_is_replaced(self):
        for when in ["replace_on_rollback_checkout", "replace_on_rollback_up"]:
            with self.subTest(when=when), self.fixture(smoke_exit=1, **{when: True}) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                restore = max(i for i, (tool, args) in enumerate(state["calls"])
                              if tool == "git" and "checkout" in args and args[-1] == "b" * 40)
                self.assertFalse(any(tool == "docker" and "exec" in args
                                     for tool, args in state["calls"][restore + 1:]))
                self.assertEqual(state["up_commits"], [fixture[8]] if when.endswith("checkout") else [fixture[8], "b" * 40])
                self.assertEqual((fixture[5] / ".deployment").read_text(), fixture[7])
                self.assertTrue(state["lock"])

    def test_unlock_failure_reports_error_without_rolling_back_committed_release(self):
        with self.fixture(lock_rm_exit=1) as fixture:
            process = self.run_deploy(fixture)
            self.assertNotEqual(process.returncode, 0)
            self.assertIn("잠금 해제", process.stderr)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["up_commits"], [fixture[8]])
            self.assertEqual(state["running"], fixture[8])
            self.assertEqual((fixture[5] / ".deployment").read_text().splitlines()[0], fixture[8])
            self.assertTrue(state["lock"])

    def test_failed_secret_only_deploy_restores_previous_secret_paths(self):
        with self.fixture(rotate=True, target="b" * 40, smoke_exit=1) as fixture:
            process = self.run_deploy(fixture)
            self.assertNotEqual(process.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["up_secret_files"], sorted(state["old_files"]))
            self.assertEqual((fixture[5] / ".deployment").read_text(), fixture[7])
            self.assertTrue(all(Path(p).is_file() for p in state["old_files"]))
            self.assertFalse(state["lock"])

    def test_second_deploy_does_not_remove_existing_lock(self):
        with self.fixture(lock=True) as fixture:
            process = self.run_deploy(fixture)
            self.assertNotEqual(process.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertTrue(state["lock"])
            self.assertNotIn("up_lock", state)

    def test_unsafe_checkpoint_or_secret_stops_before_checkout(self):
        for unsafe in ["record-mode", "secret-mode", "secret-owner-only", "secret-link", "secret-directory", "foreign-secret"]:
            with self.subTest(unsafe=unsafe), self.fixture() as fixture:
                record = fixture[5] / ".deployment"
                state = json.loads(fixture[6].read_text())
                secret = Path(state["old_files"][0])
                if unsafe == "record-mode": record.chmod(0o644)
                elif unsafe == "secret-mode": secret.chmod(0o666)
                elif unsafe == "secret-owner-only": secret.chmod(0o400)
                elif unsafe == "secret-directory":
                    secret.unlink()
                    secret.mkdir(mode=0o444)
                elif unsafe == "secret-link":
                    alternate = fixture[0] / "alternate"
                    alternate.write_text("fixture")
                    secret.unlink()
                    secret.symlink_to(alternate)
                else:
                    record.write_text(record.read_text().replace(str(secret), "/tmp/foreign-secret"))
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["head"], "c" * 40)
                self.assertNotIn("up_lock", state)

    def test_missing_checkpoint_stops_without_guessing_head(self):
        with self.fixture() as fixture:
            (fixture[5] / ".deployment").unlink()
            process = self.run_deploy(fixture)
            self.assertNotEqual(process.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["head"], "c" * 40)
            self.assertNotIn("up_lock", state)


if __name__ == "__main__":
    unittest.main()
