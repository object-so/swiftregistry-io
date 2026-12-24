"""Deployment orchestration contract; external Git/Docker/GitHub are fixture doubles."""

import json
import hashlib
from contextlib import contextmanager
from concurrent.futures import ThreadPoolExecutor
import fcntl
import os
from pathlib import Path
import pty
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import termios
import time
import unittest


MOCK = r'''import fcntl, json, os, pathlib, sys, signal, time
root = pathlib.Path(__file__).resolve().parent.parent
state_file = root / "state.json"
# Compose output and baseline queries run concurrently in the deployment pipeline.
state_lock = (root / "state.lock").open("a")
fcntl.flock(state_lock, fcntl.LOCK_EX)
state = json.loads(state_file.read_text())
tool, args = pathlib.Path(sys.argv[0]).name, sys.argv[1:]
if tool == "smoke-prod.sh": tool = "smoke"
state["calls"].append([tool, args])
def save(): state_file.write_text(json.dumps(state))
def hang_up():
    (root / "hangup").touch()
    while not (root / "disconnected").exists(): time.sleep(0.01)
def result(value="", code=0):
    save()
    fcntl.flock(state_lock, fcntl.LOCK_UN)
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
    if code == 0 and args[-1].endswith("/.deployed") and state["head"] == state["target"]:
        if state.get("hup_after_deployed"):
            save()
            os.kill(os.getppid(), signal.SIGHUP)
        if state.get("hangup_at") == "deployed": save(); hang_up()
    result(code=code)
if tool == "git":
    if "grep" in args:
        ref=args[args.index("--")-1]
        if state.get("lease_git_error") == ref: result(code=128)
        if ref == state["target"] and state.get("lease_transition"): result()
        if ref == "b"*40 and state.get("previous_lease_aware"): result()
        result(code=1)
    if "status" in args: result(state.get("dirty", ""), state.get("status_exit", 0))
    if "rev-parse" in args:
        result(state["head"] if args[-1] in ["HEAD", "HEAD^{commit}"] else state["target"])
    if "checkout" in args or "switch" in args:
        state["head"] = args[-1]
        if state.get("remove_checkout_scripts"):
            for name in ["deploy-prod.sh", "smoke-prod.sh", "deploy-runtime-baseline.py"]:
                (root / "workspace/scripts" / name).unlink(missing_ok=True)
        if args[-1] == "b" * 40 and state.get("replace_on_rollback_checkout"):
            state["lock_id"] = "replacement-lock-id"
        if args[-1] == "b" * 40 and state.get("hup_during_rollback"):
            save()
            os.kill(os.getppid(), signal.SIGHUP)
        if args[-1] == "b" * 40 and state.get("hangup_at") == "rollback": save(); hang_up()
    result()
if tool == "gh":
    value = state.get("ci", "1\tcompleted\tsuccess") if any("/attempts/" in a for a in args) else state.get("run_ci", "11\t1\tcompleted\tsuccess\t" + state["target"])
    result(value, state.get("ci_exit", 0))
if tool == "smoke":
    state["smoke_lock"] = state.get("lock", False)
    if state.get("hangup_at"): os.write(1, b"smoke output\n")
    if state.get("hangup_at") == "rollback" and state["head"] == state["target"]: result(code=1)
    state["smoke_artifact_host"] = os.environ.get("ARTIFACT_HOST")
    state.setdefault("smoke_public_hosts", []).append(os.environ.get("PUBLIC_HOST"))
    state["smoke_record"] = (root / "env/secrets/.deployment").read_text()
    state["smoke_old_files"] = all(pathlib.Path(p).exists() for p in state["old_files"])
    result(code=state.get("smoke_exit", 0))
if tool != "docker": result(code=90)
if args[:1] == ["--host"]: args = args[2:]
if args[:2] == ["context", "inspect"]: result("unix:///fixture/docker.sock")
if args[:1] == ["info"]:
    result("[]" if "SecurityOptions" in " ".join(args) else state.get("engine", "fixture-daemon"))
services = ['api', 'worker', 'migrate', 'web', 'minio-init', 'minio', 'postgres', 'redis', 'caddy']
image_roles = dict(zip(services, [1,1,1,2,3,4,5,6,7]))
if args[:1] == ['ps']:
    selected = [a.split('=',2)[-1] for a in args if a.startswith('label=com.docker.compose.service=')]
    if not selected: result()
    service = selected[0]
    if state.get('baseline_missing') == service: result()
    cid = format(services.index(service)+1, '064x')
    result(cid + ('\n' + 'e'*64 if state.get('baseline_ambiguous') == service else ''))
if args[:2] == ['container', 'inspect']:
    if args[-1] == 'swiftregistry-prod-deploy-lock':
        if state.get('baseline_sigint'): os.kill(os.getppid(), signal.SIGINT)
        result(json.dumps([{'Id': state.get('lock_id'), 'State': {'Running': state.get('lock', False)}}]))
    service = services[int(args[-1],16)-1]
    mount_roles = {'postgres': [('/var/lib/postgresql/data','pgdata')], 'redis': [('/data','redisdata')],
                   'minio':[('/data','miniodata')], 'caddy':[('/data','caddydata'),('/config','caddyconfig')]}
    mounts = [{'Type':'volume','Name':'swiftregistry-prod_'+role,'Destination':destination}
              for destination,role in mount_roles.get(service,[])]
    if state.get('baseline_spool') and service in ('caddy', 'worker'):
        mounts.append({'Type':'volume','Name':'swiftregistry-prod_transfer_spool',
                       'Destination':'/var/lib/swiftregistry/transfers','RW':service == 'caddy'})
    secret_indexes = {'postgres':[0], 'minio':[1,2], 'minio-init':[1,2,3,4], 'api':[3,4,5,6],
                      'migrate':[3,4,5,6], 'worker':[6]}
    checkpoint = root / 'env/secrets/.deployment'
    refs = [line for line in checkpoint.read_text().splitlines()[1:] if not line.startswith('env-v1 ')]
    names = state['secret_names'] + ['toss_secret_key', 'toss_webhook_security_key', 'billing_key_encryption_key']
    if service in ('api', 'migrate', 'worker'):
        secret_indexes[service] += list(range(7, len(refs)))
    mounts += [{'Type':'bind','Source':refs[i], 'RW':False,
                'Destination':'/run/secrets/'+names[i]} for i in secret_indexes.get(service,[])]
    if state.get('baseline_bad_mount') == service: mounts[0]['Name']='foreign'
    result(json.dumps([{'Id':args[-1], 'Image':'sha256:'+format(image_roles[service],'064x'),
       'Config':{'Labels':{'com.docker.compose.project':'swiftregistry-prod','com.docker.compose.service':service}},
       'State':{'Running':service not in ['migrate','minio-init'], 'Status':'exited' if service in ['migrate','minio-init'] else 'running','ExitCode':0},
       'Mounts':mounts}]))
if args[:2] == ['image','inspect'] and args[-1] == 'h1:fixture':
    result(code=1 if state.get('h1_missing') else 0)
# The containerd image store drops an untagged image on rebuild even while a container runs it.
tags = state.setdefault('image_tags', {'swiftregistry-server:prod': 'sha256:'+format(1,'064x'),
                                       'swiftregistry-web:prod': 'sha256:'+format(2,'064x')})
if args[:1] == ['tag']:
    if args[1] not in tags.values(): result(code=1)
    tags[args[2]] = args[1]
    result()
if '--build' in args or 'build' in args:
    tags['swiftregistry-server:prod'] = 'sha256:'+format(8,'064x')
    tags['swiftregistry-web:prod'] = 'sha256:'+format(9,'064x')
if args[:2] == ['image','inspect']:
    if state.get('baseline_missing_image'): result(code=1)
    if args[-1] in ('sha256:'+format(1,'064x'), 'sha256:'+format(2,'064x')) and args[-1] not in tags.values(): result(code=1)
    result(json.dumps([{'Id':args[-1]}]))
if args[:2] == ['volume','inspect']:
    role=args[-1].removeprefix('swiftregistry-prod_')
    result(json.dumps([{'Name':args[-1], 'CreatedAt':'2026-10-01T00:00:00Z', 'Driver':'local', 'Scope':'local', 'Options':None, 'Labels':{'com.docker.compose.project':'swiftregistry-prod','com.docker.compose.volume':role}}]))
if args[:1] == ['images']: result()
if args[:2] == ['builder','prune']: result()
if args[:1] == ["run"]:
    if state.get("lock"): result(code=1)
    state["lock"] = True
    state["lock_id"] = "f" * 64
    result("f" * 64)
if args[:1] == ["inspect"]: result(state.get("lock_id", "f" * 64) + " true" if state.get("lock") else "")
if args[:1] == ["rm"]:
    if state.get("lock_rm_exit"): result(code=1)
    if args[-1] == state.get("lock_id", "f" * 64): state["lock"] = False
    result()
if args[:1] != ["compose"]: result(code=91)
if "config" in args:
    if '--services' in args: result(state.get('compose_services', ''))
    if 'json' in args:
        targets = {'postgres': [('/var/lib/postgresql/data','pgdata')], 'redis': [('/data','redisdata')],
                   'minio':[('/data','miniodata')], 'caddy':[('/data','caddydata'),('/config','caddyconfig')]}
        volumes = {role:{'name':'swiftregistry-prod_'+role} for pairs in targets.values() for _,role in pairs}
        minio_image = 'h1:fixture'
        if state.get('target_volume_changed'): volumes['pgdata']['name']='foreign-pgdata'
        config = {'name':'swiftregistry-prod','volumes':volumes,
          'services':{service:{'volumes':[{'type':'volume','source':role,'target':destination} for destination,role in pairs]}
                      for service,pairs in targets.items()}}
        config['services']['minio']['image'] = minio_image
        if state.get('target_spool'):
            config['volumes']['transfer_spool'] = {'name':'swiftregistry-prod_transfer_spool'}
            writer = {'type':'volume','source':'transfer_spool','target':'/var/lib/swiftregistry/transfers'}
            config['services']['caddy']['volumes'].append(writer)
            config['services']['worker'] = {'volumes':[{**writer, 'read_only': not state.get('target_spool_writable_worker')}]}
        if state.get('target_subpath'): config['services']['postgres']['volumes'][0]['volume']={'subpath':'alternate'}
        if state.get('target_shadow'): config['services']['postgres']['volumes'].append({'type':'tmpfs','target':state['target_shadow']})
        result(json.dumps(config))
    result("postgres:fixture")
if "secrets-init" in args:
    if state.get("secrets_init_exit"): result(code=1)
    staging = pathlib.Path(os.environ["SECRETS_DIR"]) / ".staging"
    for name in state["secret_names"][:7]:
        (staging / name).write_text(("new-fixture-" if state.get("rotate") else "old-fixture-") + name)
        (staging / name).chmod(0o444)
    result()
if "stop" in args and args[-1] == "worker":
    if state.get("lose_lock_stopping_worker"): state["lock_id"] = "replacement-lock-id"
    result(code=state.get("lease_stop_exit",0))
if "ps" in args and args[-1] == "worker":
    result(state.get("lease_running_worker",""))
if "exec" in args and "postgres" in args and any("default_transaction_read_only=on" in a for a in args):
    state["lease_probe_query"] = sys.stdin.read()
    result(state.get("lease_probe","clear"),state.get("lease_probe_exit",0))
if "up" in args:
    overrides = [pathlib.Path(a) for a in args if '.override.json' in a]
    if overrides: state['rollback_override'] = json.loads(overrides[0].read_text())
    state.setdefault("up_commits", []).append(state["head"])
    state.setdefault("up_env_files", []).append(args[args.index("--env-file") + 1])
    state.setdefault("up_redirects", []).append(os.environ["REDIRECT_HOSTS_HTTP"])
    if state["head"] == state["target"] and state.get("rollback_env_change"):
        snapshot = root / "env/secrets/.env-versions/previous"
        if state["rollback_env_change"] == "missing":
            snapshot.unlink()
        elif state["rollback_env_change"] == "checkpoint":
            record = root / "env/secrets/.deployment"
            record.write_text(record.read_text().replace("env-v1 previous", "env-v1 target"))
        else:
            snapshot.write_text("changed after preflight\n")
    state["running"] = state["head"]
    state["up_lock"] = state.get("lock", False)
    if state["head"] == state["target"]:
        if state.get("lose_lock"): state["lock"] = False
        if state.get("replace_lock"): state["lock_id"] = "replacement-lock-id"
    elif state.get("replace_on_rollback_up"): state["lock_id"] = "replacement-lock-id"
    state["up_secret_files"] = sorted(v for k,v in os.environ.items() if k.startswith("SECRET_FILE_") and v)
    result(code=state.get("up_exit", 0) if state["head"] == state["target"] else 0)
if "build" in args: result(code=state.get("build_exit", 0))
if "validate" in args: result(code=state.get("validate_exit", 0))
if "exec" in args or "caddy" in args or "caddy-volume-init" in args: result()
result(code=92)
'''


TRANSITION_STUB = r'''import json, pathlib, sys
state_file = pathlib.Path(__file__).resolve().parents[2] / 'state.json'
state = json.loads(state_file.read_text())
operation = sys.argv[1]
state['calls'].append(['nonroot', sys.argv[1:]])
if operation == 'commit': state['commit_saw_record'] = (state_file.parent / 'env/secrets/.deployment').read_text().startswith(state['target'])
assert '--execute' in sys.argv and '--lock' in sys.argv and '--engine' in sys.argv
state_file.write_text(json.dumps(state))
code = state.get('nonroot_' + operation + '_exit', 0)
if code == 3: (pathlib.Path(sys.argv[sys.argv.index('--secrets-dir') + 1]) / '.nonroot-converted-unrestored').write_text('run\n')
sys.exit(code)
'''


class DeployTransactionTests(unittest.TestCase):
    def test_fixture_parallel_docker_queries_preserve_every_call(self):
        with self.fixture() as fixture:
            state = json.loads(fixture[6].read_text())
            state["calls"] = [["docker", ["info", "--format", "{{.ID}}"]] for _ in range(256)]
            fixture[6].write_text(json.dumps(state))
            def query(_):
                return subprocess.run(
                    [str(fixture[3] / "docker"), "info", "--format", "{{.ID}}"],
                    env={"PATH": os.environ["PATH"]}, text=True, capture_output=True, timeout=10)
            with ThreadPoolExecutor(max_workers=8) as pool:
                results = list(pool.map(query, range(32)))
            for result in results:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), "fixture-daemon")
            self.assertEqual(len(json.loads(fixture[6].read_text())["calls"]), 288)

    def test_prepared_host_profiles_cannot_activate_production(self):
        for profile in ('split', '../other'):
            with self.subTest(profile=profile), self.fixture() as fixture:
                with fixture[4].open('a') as output:
                    output.write('HOST_MIGRATION_PROFILE=' + profile + '\n')
                result = self.run_deploy(fixture)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('HOST_MIGRATION_PROFILE', result.stderr)
                self.assertEqual(json.loads(fixture[6].read_text())['calls'], [])

    @contextmanager
    def fixture(self, extended=False, **overrides):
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
            for folder in (scripts, checkout_scripts):
                shutil.copy2(source.with_name('deploy-runtime-baseline.py'), folder / 'deploy-runtime-baseline.py')
            helper = scripts / 'deploy-nonroot-transition.py'
            helper.write_text(TRANSITION_STUB)
            helper.chmod(0o755)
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
            if extended:
                names += ["toss_secret_key", "toss_webhook_security_key", "billing_key_encryption_key"]
            key = b"e" * 64
            (secrets / ".rev_key").write_bytes(key)
            (secrets / ".rev_key").chmod(0o600)
            old_files = []
            for name in names:
                value = "disabled" if name in names[7:] else "old-fixture-" + name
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

    def deploy_command(self, fixture, command=("deploy", "v0.13.0")):
        return ["bash", str(fixture[2] / "deploy-prod.sh"), *command]

    def deploy_environment(self, fixture, **extra_env):
        root, workspace, _, binary, env_file, *_ = fixture
        return {"PATH": str(binary) + ":" + os.environ["PATH"],
                "HOME": str(root), "PROD_ENV_FILE": str(env_file),
                "DEPLOY_REPO_ROOT": str(workspace),
                "DOCKER_HOST": "unix:///fixture/docker.sock", **extra_env}

    def run_deploy(self, fixture, command=("deploy", "v0.13.0"), **extra_env):
        return subprocess.run(
            self.deploy_command(fixture, command),
            cwd=fixture[1], text=True, capture_output=True,
            env=self.deploy_environment(fixture, **extra_env),
        )

    def stage_environment_versions(self, fixture):
        _, _, _, _, env_file, secrets, *_ = fixture
        versions = secrets / ".env-versions"
        versions.mkdir(mode=0o700)
        old = env_file.read_bytes().replace(b"www.fixture.invalid", b"legacy.fixture.invalid")
        old = old.replace(b"PUBLIC_HOST=fixture.invalid", b"PUBLIC_HOST=legacy-public.fixture.invalid")
        for version, contents in (("previous", old), ("target", env_file.read_bytes())):
            path = versions / version
            path.write_bytes(contents)
            path.chmod(0o600)
        checkpoint = secrets / ".deployment"
        with checkpoint.open("a") as output:
            output.write(f"env-v1 previous {hashlib.sha256(old).hexdigest()}\n")
        return checkpoint.read_bytes()

    def test_versioned_env_rollback_restores_exact_file_and_redirects(self):
        for spool in (False, True):
            with self.subTest(spool=spool), self.fixture(up_exit=1, baseline_spool=spool, target_spool=spool) as fixture:
                checkpoint = self.stage_environment_versions(fixture)
                result = self.run_deploy(fixture, PROD_ENV_VERSION="target")
                self.assertNotEqual(result.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["up_commits"], [fixture[8], "b" * 40])
                self.assertEqual(state["up_env_files"], [str(fixture[5] / ".env-versions/target"), str(fixture[5] / ".env-versions/previous")])
                self.assertEqual(state["up_redirects"], ["http://www.fixture.invalid", "http://legacy.fixture.invalid"])
                self.assertEqual(state["smoke_public_hosts"], ["legacy-public.fixture.invalid"])
                self.assertEqual((fixture[5] / ".deployment").read_bytes(), checkpoint)
                if spool:
                    self.assertEqual(state["rollback_override"]["volumes"]["transfer_spool"],
                                     {"name": "swiftregistry-prod_transfer_spool", "external": True})

    def test_versioned_env_rollback_withholds_up_if_snapshot_disappears_or_changes(self):
        for failure in ("missing", "tampered"):
            with self.subTest(failure=failure), self.fixture(up_exit=1, rollback_env_change=failure) as fixture:
                checkpoint = self.stage_environment_versions(fixture)
                result = self.run_deploy(fixture, PROD_ENV_VERSION="target")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("이전 환경 버전", result.stderr)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["up_commits"], [fixture[8]])
                self.assertEqual(len(list(fixture[5].glob(".rollback-baseline-*.json"))), 2)
                self.assertEqual((fixture[5] / ".deployment").read_bytes(), checkpoint)

    def test_versioned_env_rollback_rejects_replaced_checkpoint(self):
        with self.fixture(up_exit=1, rollback_env_change="checkpoint") as fixture:
            checkpoint = self.stage_environment_versions(fixture)
            result = self.run_deploy(fixture, PROD_ENV_VERSION="target")
            self.assertNotEqual(result.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["up_commits"], [fixture[8]])
            self.assertEqual(len(list(fixture[5].glob(".rollback-baseline-*.json"))), 2)
            self.assertEqual((fixture[5] / ".deployment").read_bytes(),
                             checkpoint.replace(b"env-v1 previous", b"env-v1 target"))

    def test_versioned_env_deploy_records_target_only_after_smoke(self):
        with self.fixture() as fixture:
            checkpoint = self.stage_environment_versions(fixture)
            result = self.run_deploy(fixture, PROD_ENV_VERSION="target")
            self.assertEqual(result.returncode, 0, result.stderr)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["smoke_record"].encode(), checkpoint)
            digest = hashlib.sha256(fixture[4].read_bytes()).hexdigest()
            lines = (fixture[5] / ".deployment").read_text().splitlines()
            self.assertEqual(lines[0], fixture[8])
            self.assertEqual(lines[-1], f"env-v1 target {digest}")

    def test_versioned_env_plain_up_cannot_bypass_checkpoint(self):
        with self.fixture() as fixture:
            checkpoint = self.stage_environment_versions(fixture)
            result = self.run_deploy(fixture, command=("up",))
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("up_commits", json.loads(fixture[6].read_text()))
            self.assertEqual((fixture[5] / ".deployment").read_bytes(), checkpoint)

    def test_versioned_env_unavailable_or_inconsistent_stops_before_checkout(self):
        for failure in ("missing", "symlink", "different", "legacy", "version-less"):
            with self.subTest(failure=failure), self.fixture() as fixture:
                if failure != "legacy":
                    self.stage_environment_versions(fixture)
                if failure == "missing":
                    (fixture[5] / ".env-versions/previous").unlink()
                if failure == "symlink":
                    target = fixture[5] / ".env-versions/target"
                    target.unlink()
                    target.symlink_to(fixture[4])
                if failure == "different":
                    with fixture[4].open("a") as output:
                        output.write("FIXTURE_NEW=value\n")
                params = {} if failure == "version-less" else {"PROD_ENV_VERSION": "target"}
                checkpoint = (fixture[5] / ".deployment").read_bytes()
                result = self.run_deploy(fixture, **params)
                self.assertNotEqual(result.returncode, 0)
                calls = json.loads(fixture[6].read_text())["calls"]
                self.assertFalse(any(tool == "git" and "checkout" in args for tool, args in calls))
                self.assertEqual((fixture[5] / ".deployment").read_bytes(), checkpoint)

    def order(self, state):
        names = []
        for tool, args in state['calls']:
            if tool == 'nonroot': names.append(args[0])
            elif tool == 'docker' and 'compose' in args and 'up' in args: names.append('up')
            elif tool == 'docker' and 'compose' in args and 'build' in args: names.append('build')
            elif tool == 'docker' and 'compose' in args and 'caddy-volume-init' in args and 'run' in args: names.append('init')
            elif tool == 'docker' and 'compose' in args and 'validate' in args:
                names.append('validate-root' if '0:0' in args else 'validate')
        return names

    def transition_env(self, fixture):
        snapshots = fixture[0] / 'snapshots'
        snapshots.mkdir(mode=0o700)
        return dict(NONROOT_TRANSITION_SNAPSHOT_DIR=str(snapshots))

    def run_transition(self, fixture):
        root, workspace, scripts, binary, env_file, *_ = fixture
        return subprocess.run(
            ['bash', str(scripts / 'deploy-prod.sh'), 'deploy', 'v0.13.0'], cwd=workspace, text=True, capture_output=True,
            env={'PATH': str(binary) + ':' + os.environ['PATH'], 'HOME': str(root), 'PROD_ENV_FILE': str(env_file),
                 'DEPLOY_REPO_ROOT': str(workspace), 'DOCKER_HOST': 'unix:///fixture/docker.sock', **self.transition_env(fixture)})

    def test_deploy_without_flag_never_touches_transition(self):
        with self.fixture() as fixture:
            self.assertEqual(self.run_deploy(fixture).returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), ['validate', 'up'])

    def test_transition_runs_inside_lock_before_stack_and_validate_avoids_guard(self):
        with self.fixture() as fixture:
            result = self.run_transition(fixture)
            self.assertEqual(result.returncode, 0, result.stderr)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(self.order(state), ['validate-root', 'build', 'transition', 'up', 'commit'])
            self.assertTrue(state['commit_saw_record'])
            args = next(a for t, a in state['calls'] if t == 'nonroot')
            self.assertEqual(args[args.index('--lock') + 1], 'f' * 64)

    def test_build_failure_before_transition_leaves_stack_alone(self):
        with self.fixture(build_exit=1) as fixture:
            self.assertNotEqual(self.run_transition(fixture).returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), ['validate-root', 'build'])

    def test_missing_minio_image_stops_before_build_and_transition(self):
        with self.fixture(h1_missing=True) as fixture:
            result = self.run_transition(fixture)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), ['validate-root'])

    def test_refused_restore_leaves_marker_and_next_failure_does_not_roll_back(self):
        with self.fixture(up_exit=1, nonroot_restore_exit=3) as fixture:
            self.run_transition(fixture)
            marker = fixture[5] / '.nonroot-converted-unrestored'
            self.assertTrue(marker.exists())
            for path in fixture[5].glob('.rollback-baseline-*'): path.unlink()
            state = json.loads(fixture[6].read_text()); state['calls'] = []; state['head'] = 'c' * 40
            fixture[6].write_text(json.dumps(state))
            (fixture[1] / 'docker-compose.prod.yml').write_text('# non-root 전환 필요\nservices: {}\n')
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(self.order(state), ['validate', 'up'])
            self.assertIn('전진 복구', result.stderr)
            self.assertNotEqual(state['head'], 'b' * 40)
            self.assertTrue(marker.exists())

    def test_marker_refuses_compose_without_non_root_guard(self):
        with self.fixture() as fixture:
            (fixture[5] / '.nonroot-converted-unrestored').write_text('x\n')
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), [])

    def test_successful_deploy_clears_marker(self):
        with self.fixture() as fixture:
            marker = fixture[5] / '.nonroot-converted-unrestored'
            marker.write_text('x\n')
            (fixture[1] / 'docker-compose.prod.yml').write_text('# non-root 전환 필요\nservices: {}\n')
            result = self.run_deploy(fixture)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(marker.exists())

    def test_fresh_caddy_volume_is_prepared_before_validate(self):
        with self.fixture(compose_services='caddy\ncaddy-volume-init\n') as fixture:
            self.assertEqual(self.run_deploy(fixture).returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), ['init', 'validate', 'up'])

    def test_failed_up_restores_snapshot_before_old_stack_starts(self):
        with self.fixture(up_exit=1) as fixture:
            self.assertNotEqual(self.run_transition(fixture).returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), ['validate-root', 'build', 'transition', 'up', 'restore', 'up'])

    def test_failed_transition_restores_and_recovers_old_stack(self):
        with self.fixture(nonroot_transition_exit=1) as fixture:
            result = self.run_transition(fixture)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), ['validate-root', 'build', 'transition', 'restore', 'up'])

    def test_refused_restore_withholds_old_root_stack_and_keeps_ledger(self):
        with self.fixture(up_exit=1, nonroot_restore_exit=3) as fixture:
            result = self.run_transition(fixture)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(self.order(json.loads(fixture[6].read_text())), ['validate-root', 'build', 'transition', 'up', 'restore'])
            self.assertIn('수동 복구', result.stderr)
            self.assertTrue(list(fixture[5].glob('.rollback-baseline-*')))

    def test_transition_flag_is_rejected_outside_deploy(self):
        with self.fixture() as fixture:
            root, workspace, scripts, binary, env_file, *_ = fixture
            result = subprocess.run(['bash', str(scripts / 'deploy-prod.sh'), 'up'], cwd=workspace, text=True, capture_output=True,
                env={'PATH': str(binary) + ':' + os.environ['PATH'], 'HOME': str(root), 'PROD_ENV_FILE': str(env_file),
                     'DOCKER_HOST': 'unix:///fixture/docker.sock', **self.transition_env(fixture)})
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse([c for c in json.loads(fixture[6].read_text())['calls'] if c[0] == 'docker' and 'up' in c[1]])

    def test_rollback_uses_captured_original_ids_without_build_or_pull(self):
        with self.fixture(up_exit=1) as fixture:
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            state = json.loads(fixture[6].read_text())
            ups = [args for tool, args in state['calls'] if tool == 'docker' and 'up' in args]
            self.assertEqual(len(ups), 2)
            self.assertIn('--no-build', ups[-1]); self.assertNotIn('--build', ups[-1])
            self.assertIn('--pull', ups[-1]); self.assertIn('never', ups[-1])
            override = state['rollback_override']
            self.assertEqual(override['services']['api']['image'], 'sha256:' + format(1,'064x'))
            self.assertEqual(override['services']['migrate']['image'], override['services']['worker']['image'])
            self.assertEqual(override['services']['secrets-init']['image'], override['services']['postgres']['image'])
            self.assertEqual(set(override['volumes']), {'pgdata','redisdata','miniodata','caddydata','caddyconfig'})
            self.assertFalse(list(fixture[5].glob('.rollback-baseline-*')))

    def test_rollback_reuses_the_capture_and_read_only_transfer_spool(self):
        with self.fixture(up_exit=1, baseline_spool=True, target_spool=True) as fixture:
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state['rollback_override']['volumes']['transfer_spool'],
                             {'name': 'swiftregistry-prod_transfer_spool', 'external': True})
            self.assertEqual(len(state['up_commits']), 2)

    def test_review_rejects_the_existing_spool_being_missing_or_writable_by_worker(self):
        for overrides in ({}, {'target_spool': True, 'target_spool_writable_worker': True}):
            with self.subTest(overrides=overrides), self.fixture(baseline_spool=True, **overrides) as fixture:
                result = self.run_deploy(fixture)
                self.assertNotEqual(result.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertFalse(any(tool == 'docker' and 'up' in args for tool, args in state['calls']))

    def test_up_keeps_old_secret_revisions_while_baseline_is_unreconciled(self):
        with self.fixture() as fixture:
            stale = fixture[5] / ('postgres_password.' + '0'*16)
            stale.write_text('previous')
            (fixture[5] / ('.rollback-baseline-' + 'f'*64 + '.json')).write_text('{}')
            result = self.run_deploy(fixture, ('up',))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(stale.exists())

    def test_up_prunes_old_secret_revisions_without_baseline(self):
        with self.fixture() as fixture:
            stale = fixture[5] / ('postgres_password.' + '0'*16)
            stale.write_text('previous')
            result = self.run_deploy(fixture, ('up',))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(stale.exists())

    def test_absent_init_baseline_fails_before_checkout_or_stack_change(self):
        with self.fixture(baseline_missing='minio-init') as fixture:
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertFalse(state.get('up_commits'))
            self.assertFalse(any(tool == 'git' and 'checkout' in args and state['target'] in args
                                 for tool, args in state['calls']))

    def test_baseline_rejects_ambiguous_missing_image_or_foreign_volume(self):
        for fault in ({'baseline_ambiguous':'minio-init'}, {'baseline_missing_image':True},
                      {'baseline_bad_mount':'minio'}, {'target_volume_changed':True}):
            with self.subTest(fault=fault), self.fixture(**fault) as fixture:
                result = self.run_deploy(fixture)
                self.assertNotEqual(result.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertFalse(state.get('up_commits'))
                self.assertFalse(state.get('lock'))
                self.assertFalse(list(fixture[5].glob('.rollback-baseline-*')))

    def test_tampered_override_is_rejected_and_original_volumes_are_not_removed(self):
        with self.fixture(lock=True, lock_id='f'*64) as fixture:
            root, _, scripts, binary, _, secrets, state_file, *_ = fixture
            args = [sys.executable, '-I', str(scripts / 'deploy-runtime-baseline.py'), 'capture',
                    '--directory', str(secrets), '--lock', 'f'*64,
                    '--engine', 'fixture-daemon', '--commit', 'b'*40]
            env = dict(os.environ, DOCKER_BIN=str(binary / 'docker'), DOCKER_HOST='unix:///fixture/docker.sock')
            captured = subprocess.run(args, env=env, text=True, capture_output=True, timeout=30)
            self.assertEqual(captured.returncode, 0, captured.stderr)
            override = secrets / ('.rollback-baseline-' + 'f'*64 + '.override.json')
            data = json.loads(override.read_text()); data['volumes']['pgdata']['name'] = 'foreign'
            override.write_text(json.dumps(data))
            args[3] = 'verify'
            verified = subprocess.run(args + ['--sha', captured.stdout.strip()], env=env,
                                      text=True, capture_output=True, timeout=30)
            self.assertNotEqual(verified.returncode, 0)
            state = json.loads(state_file.read_text())
            self.assertFalse(any(tool == 'docker' and ('rm' in call or 'up' in call)
                                 for tool, call in state['calls']))

    def test_low_disk_stops_before_stack_change(self):
        with self.fixture() as fixture:
            binary, state_file = fixture[3], fixture[6]
            df = binary / 'df'
            df.write_text('#!/bin/sh\necho header\necho "fs 1 1 15728639 99% /"\n')
            df.chmod(0o755)
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('15GB', result.stderr)
            state = json.loads(state_file.read_text())
            self.assertFalse(state.get('up_commits'))
            prunes = [call for tool, call in state['calls'] if tool == 'docker' and 'prune' in call]
            self.assertEqual(prunes, [['builder', 'prune', '-f']])

    def test_capture_lost_stdout_preserves_evidence_and_blocks_next_deploy(self):
        with self.fixture() as fixture:
            root, _, _, binary, _, secrets, state_file, *_ = fixture
            wrapper = binary / 'python3'
            wrapper.write_text(f'#!{sys.executable}\n' + """import os, signal, subprocess, sys
result = subprocess.run([sys.executable, *sys.argv[1:]], stdout=subprocess.PIPE)
if 'deploy-runtime-baseline.py' in ' '.join(sys.argv) and 'capture' in sys.argv and result.returncode == 0:
    os.kill(os.getpid(), signal.SIGKILL)
sys.stdout.buffer.write(result.stdout)
raise SystemExit(result.returncode)
""")
            wrapper.chmod(0o755)
            first = self.run_deploy(fixture)
            self.assertNotEqual(first.returncode, 0)
            self.assertIn('baseline capture completion indeterminate', first.stderr)
            self.assertEqual(len(list(secrets.glob('.rollback-baseline-*'))), 2)
            state = json.loads(state_file.read_text())
            self.assertFalse(state.get('up_commits'))
            before = len(state['calls'])
            second = self.run_deploy(fixture)
            self.assertNotEqual(second.returncode, 0)
            self.assertIn('unreconciled runtime baseline', second.stderr)
            later = json.loads(state_file.read_text())['calls'][before:]
            self.assertFalse(any(tool == 'docker' and 'container' in args for tool, args in later))
            self.assertFalse(any(tool == 'git' and 'checkout' in args and state['target'] in args
                                 for tool, args in later))
            self.assertEqual(len(list(secrets.glob('.rollback-baseline-*'))), 2)
        self.assertFalse(root.exists())

    def test_review_target_rejects_subpath_and_shadow_mounts(self):
        for fault in ({'target_subpath':True}, {'target_shadow':'/var/lib/postgresql/data/base'},
                      {'target_shadow':'/var/lib/postgresql'}):
            with self.subTest(fault=fault), self.fixture(**fault) as fixture:
                result = self.run_deploy(fixture)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(json.loads(fixture[6].read_text()).get('up_commits'))

    def test_review_capture_sigint_preserves_intent_and_blocks_retry(self):
        for during_write in (False, True):
            with self.subTest(during_write=during_write), self.fixture(baseline_sigint=not during_write) as fixture:
                root, _, _, binary, _, secrets, state_file, *_ = fixture
                if during_write:
                    wrapper = binary / 'python3'
                    wrapper.write_text(f'#!{sys.executable}\n' + """import os, pathlib, runpy, signal, sys
if 'capture' not in sys.argv:
    os.execv(sys.executable,[sys.executable,*sys.argv[1:]])
script=sys.argv[2]; sys.argv=[script,*sys.argv[3:]]
original=os.fsync
base=pathlib.Path(__file__).resolve().parent.parent/'env/secrets'/('.rollback-baseline-'+'f'*64+'.json')
def interrupted(fd):
    original(fd)
    if base.exists(): signal.raise_signal(signal.SIGINT)
os.fsync=interrupted
runpy.run_path(script,run_name='__main__')
""")
                    wrapper.chmod(0o755)
                result = self.run_deploy(fixture)
                self.assertNotEqual(result.returncode, 0)
                self.assertTrue(list(secrets.glob('*.intent.json')))
                state = json.loads(state_file.read_text()); state['baseline_sigint']=False
                state_file.write_text(json.dumps(state))
                retry = self.run_deploy(fixture)
                self.assertNotEqual(retry.returncode, 0)
                self.assertIn('unreconciled runtime baseline', retry.stderr)
                self.assertFalse(json.loads(state_file.read_text()).get('up_commits'))
            self.assertFalse(root.exists())

    def test_review_cleanup_preserves_records_after_engine_or_lock_change(self):
        for fault in ({'engine':'another-daemon'}, {'lock_id':'e'*64}, {'lock':False}, {'intent_symlink':True}):
            with self.subTest(fault=fault), self.fixture(lock=True, lock_id='f'*64) as fixture:
                root, _, scripts, binary, _, secrets, state_file, *_ = fixture
                args=[sys.executable,'-I',str(scripts/'deploy-runtime-baseline.py'),'capture',
                      '--directory',str(secrets),'--lock','f'*64,'--engine','fixture-daemon','--commit','b'*40]
                env=dict(os.environ,DOCKER_BIN=str(binary/'docker'),DOCKER_HOST='unix:///fixture/docker.sock')
                captured=subprocess.run(args,env=env,text=True,capture_output=True,timeout=30)
                self.assertEqual(captured.returncode,0,captured.stderr)
                before={p.name:p.read_bytes() for p in secrets.glob('.rollback-baseline-*')}
                if fault.get('intent_symlink'):
                    (secrets / ('.rollback-baseline-'+'f'*64+'.intent.json')).symlink_to(secrets/'missing-intent-target')
                state=json.loads(state_file.read_text()); state.update(fault); state_file.write_text(json.dumps(state))
                args[3]='cleanup'
                cleaned=subprocess.run(args+['--sha',captured.stdout.strip()],env=env,text=True,capture_output=True,timeout=30)
                self.assertNotEqual(cleaned.returncode,0)
                self.assertEqual({p.name:p.read_bytes() for p in secrets.glob('.rollback-baseline-*')
                                  if not p.is_symlink()},before)

    def test_review_intent_unlink_failure_is_not_success_or_cleanup(self):
        with self.fixture() as fixture:
            root, _, _, binary, _, secrets, state_file, *_ = fixture
            wrapper = binary / 'python3'
            wrapper.write_text(f'#!{sys.executable}\n' + """import os,pathlib,runpy,sys
if 'capture' not in sys.argv: os.execv(sys.executable,[sys.executable,*sys.argv[1:]])
script=sys.argv[2];sys.argv=[script,*sys.argv[3:]]
original=pathlib.Path.unlink
def denied(path,*args,**kwargs):
    if path.name.endswith('.intent.json'): raise PermissionError('synthetic unlink denial')
    return original(path,*args,**kwargs)
pathlib.Path.unlink=denied
runpy.run_path(script,run_name='__main__')
""")
            wrapper.chmod(0o755)
            result=self.run_deploy(fixture)
            self.assertNotEqual(result.returncode,0)
            self.assertTrue(list(secrets.glob('*.intent.json')))
            self.assertFalse(json.loads(state_file.read_text()).get('up_commits'))
        self.assertFalse(root.exists())

    def test_legacy_seven_secret_record_expands_with_billing_disabled(self):
        with self.fixture() as fixture:
            self.assertEqual(len(fixture[7].splitlines()), 8)
            result = self.run_deploy(fixture)
            self.assertEqual(result.returncode, 0, result.stderr)
            lines = (fixture[5] / '.deployment').read_text().splitlines()
            self.assertEqual(len(lines), 11)
            self.assertEqual(lines[1:8], fixture[7].splitlines()[1:])
            self.assertEqual([Path(p).read_text() for p in lines[8:]], ['disabled'] * 3)
            result = self.run_deploy(fixture)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_configured_billing_secrets_use_revision_files(self):
        with self.fixture() as fixture:
            # Initialize new secrets separately on the previous successful commit.
            state = json.loads(fixture[6].read_text())
            state['target'] = fixture[7].splitlines()[0]
            fixture[6].write_text(json.dumps(state))
            values = ['test_sk_fixture', 'fixture-webhook', 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=']
            with fixture[4].open('a') as output:
                output.write('\nBILLING_ENABLED=true\n')
                for name, value in zip(['TOSS_SECRET_KEY', 'TOSS_WEBHOOK_SECURITY_KEY', 'BILLING_KEY_ENCRYPTION_KEY'], values):
                    output.write(name + '=' + value + '\n')
            result = self.run_deploy(fixture)
            self.assertEqual(result.returncode, 0, result.stderr)
            refs = (fixture[5] / '.deployment').read_text().splitlines()[8:]
            self.assertEqual([Path(p).read_text() for p in refs], values)
            self.assertTrue(all(Path(p).stat().st_mode & 0o777 == 0o444 for p in refs))
            result = self.run_deploy(fixture)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_extended_record_checks_billing_secret_bind_and_restores_on_failure(self):
        with self.fixture() as fixture:
            result = self.run_deploy(fixture)
            self.assertEqual(result.returncode, 0, result.stderr)
            record = (fixture[5] / '.deployment').read_text()
            state = json.loads(fixture[6].read_text())
            state['smoke_exit'] = 1
            fixture[6].write_text(json.dumps(state))
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual((fixture[5] / '.deployment').read_text(), record)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state['up_secret_files'], sorted(record.splitlines()[1:]))

    def test_billing_enabled_missing_secret_rejects_before_stack_start(self):
        with self.fixture() as fixture:
            with fixture[4].open('a') as output:
                output.write('\nBILLING_ENABLED=true\n')
            result = self.run_deploy(fixture)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual((fixture[5] / '.deployment').read_text(), fixture[7])
            self.assertNotIn(fixture[8], json.loads(fixture[6].read_text()).get('up_commits', []))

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

    def test_first_lease_rollback_checks_stopped_worker_before_old_stack(self):
        for verdict in ("clear", "legacy"):
            with self.subTest(verdict=verdict), self.fixture(lease_transition=True, up_exit=1, lease_probe=verdict) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["up_commits"], [fixture[8], "b"*40])
                stop = next(i for i,(tool,args) in enumerate(state["calls"])
                            if tool == "docker" and args[-2:] == ["stop","worker"])
                inspect = next(i for i,(tool,args) in enumerate(state["calls"])
                               if tool == "docker" and "postgres" in args and any("default_transaction_read_only" in a for a in args))
                rollback = next(i for i,(tool,args) in enumerate(state["calls"])
                                if tool == "docker" and "up" in args and "--no-build" in args)
                self.assertLess(stop, inspect)
                self.assertLess(inspect, rollback)
                self.assertIn("lease_id IS NOT NULL OR lease_expires_at IS NOT NULL",state["lease_probe_query"])
                self.assertFalse(list(fixture[5].glob(".rollback-baseline-*")))

    def test_first_lease_rollback_refuses_when_safety_cannot_be_verified(self):
        failures = ({"lease_probe":"claim-present"}, {"lease_probe":"unknown"}, {"lease_probe_exit":1},
                    {"lease_stop_exit":1}, {"lease_running_worker":"still-running"},
                    {"lose_lock_stopping_worker":True})
        for fault in failures:
            with self.subTest(fault=fault), self.fixture(lease_transition=True, up_exit=1, **fault) as fixture:
                process = self.run_deploy(fixture)
                self.assertNotEqual(process.returncode, 0)
                state = json.loads(fixture[6].read_text())
                self.assertEqual(state["up_commits"], [fixture[8]])
                self.assertEqual((fixture[5]/".deployment").read_text(),fixture[7])
                self.assertTrue(list(fixture[5].glob(".rollback-baseline-*")))
                self.assertIn("작업 임대",process.stderr)

    def test_rollback_to_lease_aware_worker_skips_first_upgrade_check(self):
        with self.fixture(lease_transition=True, previous_lease_aware=True, up_exit=1) as fixture:
            process = self.run_deploy(fixture)
            self.assertNotEqual(process.returncode, 0)
            state = json.loads(fixture[6].read_text())
            self.assertEqual(state["up_commits"], [fixture[8], "b"*40])
            self.assertNotIn("lease_probe_query",state)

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
                extended=True, rotate=rotate, target=("b" if rotate else "a") * 40, smoke_exit=smoke_exit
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
            with self.subTest(rotate=rotate), self.fixture(extended=True, rotate=rotate) as fixture:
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

    def assert_rolled_back(self, fixture, returncode, output):
        *_, secrets, state_file, old_record, target = fixture
        self.assertEqual(returncode, 1, output)
        state = json.loads(state_file.read_text())
        previous = old_record.splitlines()[0]
        self.assertEqual(state["up_commits"], [target, previous])
        self.assertEqual(state["head"], previous)
        self.assertEqual(state["running"], previous)
        self.assertEqual((secrets / ".deployment").read_text(), old_record)
        self.assertEqual((secrets / ".deployed").read_text().splitlines(), state["old_files"])
        self.assertIn("이전 배포 복구 스모크 통과", output)
        self.assertFalse(list(secrets.glob(".rollback-baseline-*")))
        self.assertFalse(list(secrets.glob(".deployment.*")))
        self.assertFalse(state["lock"])

    def test_second_signal_before_rollback_starts_does_not_abandon_it(self):
        handlers = re.findall(r"^\ttrap (?:'exit |\").*(?:INT|PIPE)$", (Path(__file__).parents[1] / "deploy-prod.sh").read_text(), re.M)
        self.assertEqual(len(handlers), 2)
        for first in ("HUP", "TERM", "INT", "PIPE"):
            for second in ("HUP", "TERM", "INT", "PIPE"):
                with self.subTest(first=first, second=second):
                    script = "\n".join([
                        "deploy_finish() { kill -%s $$; echo rollback; }" % second,
                        "trap 'deploy_finish \"$?\"' EXIT", *handlers, "kill -%s $$" % first, "echo survived"])
                    result = subprocess.run(["bash", "-c", script], capture_output=True, text=True, timeout=10)
                    self.assertEqual(result.stdout, "rollback\n")
                    self.assertEqual(result.returncode, 130 if first == "INT" else 143)

    def test_sighup_before_checkpoint_commit_rolls_back_and_cleans_up(self):
        for repeated in (False, True):
            with self.subTest(repeated=repeated), \
                    self.fixture(hup_after_deployed=True, hup_during_rollback=repeated) as fixture:
                process = self.run_deploy(fixture)
                self.assert_rolled_back(fixture, process.returncode, process.stdout + process.stderr)

    def test_lost_terminal_does_not_interrupt_rollback(self):
        for moment in ("deployed", "rollback"):
            with self.subTest(moment=moment), self.fixture(hangup_at=moment) as fixture:
                root, secrets = fixture[0], fixture[5]
                master, terminal = pty.openpty()
                process = subprocess.Popen(
                    self.deploy_command(fixture), cwd=fixture[1], env=self.deploy_environment(fixture),
                    stdin=terminal, stdout=terminal, stderr=terminal, start_new_session=True,
                    preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0),
                )
                os.close(terminal)
                try:
                    while not (root / "hangup").exists() and process.poll() is None:
                        if select.select([master], [], [], 0.05)[0]:
                            os.read(master, 65536)
                    os.close(master)
                    (root / "disconnected").touch()
                    returncode = process.wait(timeout=60)
                finally:
                    if process.poll() is None: os.killpg(process.pid, signal.SIGKILL)
                log = secrets / ".deploy-finish.log"
                deadline = time.monotonic() + 10  # tee may still be writing after the script exits
                while "이전 배포 복구 스모크 통과" not in log.read_text() and time.monotonic() < deadline:
                    time.sleep(0.05)
                self.assert_rolled_back(fixture, returncode, log.read_text())
                self.assertEqual(log.stat().st_mode & 0o777, 0o600)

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
