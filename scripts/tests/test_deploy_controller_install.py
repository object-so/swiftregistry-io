"""Exercise controller installation using disposable real Git repositories."""

from contextlib import contextmanager
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1] / "install-deploy-controller.py"
SPEC = importlib.util.spec_from_file_location("deploy_controller_install", SOURCE)
INSTALLER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(INSTALLER)


class DeployControllerInstallTests(unittest.TestCase):
    @contextmanager
    def fixture(self):
        with tempfile.TemporaryDirectory(prefix="controller-install-") as directory:
            root = Path(directory).resolve()
            repository = root / "checkout with spaces"
            repository.mkdir()
            scripts = repository / "scripts"
            scripts.mkdir()
            (scripts / "deploy-prod.sh").write_text(
                '#!/usr/bin/env bash\nprintf "%s\\n" "$DEPLOY_REPO_ROOT"\n')
            (scripts / 'deploy-runtime-baseline.py').write_text('# fixture immutable baseline helper\n')
            (scripts / 'deploy-nonroot-transition.py').write_text('# fixture transition helper\n')
            (scripts / "smoke-prod.sh").write_text('#!/usr/bin/env bash\nexit 0\n')

            def git(*args):
                return subprocess.check_output(["git", "-C", str(repository), *args],
                                               stderr=subprocess.PIPE, timeout=10).decode().strip()

            git("init")
            git("add", ".")
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "commit", "-m", "fixture")
            yield root, repository, git

    def test_committed_controller_survives_source_removal_and_pins_repository(self):
        with self.fixture() as (root, repository, git):
            destination = root / "controller"
            commit = INSTALLER.install(repository, destination)
            self.assertEqual(commit, git("rev-parse", "HEAD"))
            self.assertEqual((destination / "source-commit").read_text(), commit + "\n")
            self.assertEqual((destination / "scripts/deploy-prod.sh").read_bytes(),
                             (repository / "scripts/deploy-prod.sh").read_bytes())
            for name in ["deploy-prod.sh", "smoke-prod.sh", "deploy-runtime-baseline.py", "deploy-nonroot-transition.py"]:
                (repository / "scripts" / name).unlink()
            for _ in range(2):
                result = subprocess.run([str(destination / "deploy"), "config"],
                                        env=dict(os.environ, DEPLOY_REPO_ROOT="/wrong-checkout"),
                                        text=True, capture_output=True, timeout=10)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), str(repository))
            self.assertEqual((destination / 'scripts/deploy-runtime-baseline.py').read_text(), '# fixture immutable baseline helper\n')
            self.assertEqual((destination / 'scripts/deploy-nonroot-transition.py').read_text(), '# fixture transition helper\n')
            self.assertEqual(destination.stat().st_mode & 0o777, 0o700)
            self.assertEqual((destination / "source-commit").stat().st_mode & 0o777, 0o600)

    def test_dirty_source_and_existing_destination_are_preserved(self):
        with self.fixture() as (root, repository, git):
            destination = root / "controller"
            untracked = repository / "user-file"
            untracked.write_text("preserve")
            with self.assertRaises(ValueError):
                INSTALLER.install(repository, destination)
            self.assertFalse(destination.exists())
            untracked.unlink()
            destination.mkdir()
            sentinel = destination / "user-file"
            sentinel.write_text("preserve")
            with self.assertRaises(FileExistsError):
                INSTALLER.install(repository, destination)
            self.assertEqual(sentinel.read_text(), "preserve")

    def test_inside_checkout_relative_and_unsafe_parent_are_rejected(self):
        with self.fixture() as (root, repository, git):
            for destination in [repository / "controller", Path("controller")]:
                with self.subTest(destination=destination), self.assertRaises(ValueError):
                    INSTALLER.install(repository, destination)
            unsafe = root / "unsafe"
            unsafe.mkdir(mode=0o777)
            unsafe.chmod(0o777)
            with self.assertRaises(ValueError):
                INSTALLER.install(repository, unsafe / "controller")
            alias = root / "alias"
            alias.symlink_to(root, target_is_directory=True)
            with self.assertRaises(ValueError):
                INSTALLER.install(repository, alias / "controller")

    def test_failed_install_removes_only_its_new_bundle(self):
        with self.fixture() as (root, repository, git):
            destination = root / "controller"
            sentinel = root / "preserve"
            sentinel.write_text("user")
            original = Path.open

            def fail_smoke(path, *args, **kwargs):
                if path == destination / "scripts/smoke-prod.sh":
                    raise OSError("fixture write failure")
                return original(path, *args, **kwargs)

            with patch.object(Path, "open", fail_smoke), self.assertRaises(OSError):
                INSTALLER.install(repository, destination)
            self.assertFalse(destination.exists())
            self.assertEqual(sentinel.read_text(), "user")


if __name__ == "__main__":
    unittest.main()
