#!/usr/bin/env python3
"""Install committed deployment scripts outside the checkout; never deploy a stack."""

import argparse
import os
from pathlib import Path
import shlex
import shutil
import signal
import stat
import subprocess


def install(repository: Path, destination: Path) -> str:
    repository = repository.resolve(strict=True)
    if not destination.is_absolute() or ".." in destination.parts:
        raise ValueError("controller destination must be an absolute path without '..'")
    if destination.is_relative_to(repository):
        raise ValueError("controller must be outside the checkout")
    for parent in [destination.parent, *destination.parent.parents]:
        mode = parent.lstat()
        sticky_root = mode.st_uid == 0 and bool(mode.st_mode & stat.S_ISVTX)
        if (not stat.S_ISDIR(mode.st_mode) or parent.is_symlink()
                or mode.st_uid not in (0, os.getuid())
                or (mode.st_mode & 0o022 and not sticky_root)):
            raise ValueError("controller ancestor has unsafe ownership or permissions")

    def git(*args: str) -> bytes:
        return subprocess.check_output(["git", "-C", str(repository), *args], timeout=60)

    if git("status", "--porcelain=v1", "--untracked-files=all").strip():
        raise ValueError("install only from a clean, reviewed checkout")
    commit = git("rev-parse", "--verify", "HEAD^{commit}").decode().strip()
    scripts = {name: git("show", f"{commit}:scripts/{name}")
               for name in ("deploy-prod.sh", "smoke-prod.sh", "deploy-runtime-baseline.py", "deploy-nonroot-transition.py")}
    destination.mkdir(mode=0o700)
    try:
        folder = destination / "scripts"
        folder.mkdir(mode=0o700)
        for name, content in scripts.items():
            path = folder / name
            with path.open("xb") as output:
                output.write(content)
            path.chmod(0o700)
        launcher = destination / "deploy"
        with launcher.open("x") as output:
            output.write("#!/usr/bin/env bash\nset -euo pipefail\n"
                         + "export DEPLOY_REPO_ROOT=" + shlex.quote(str(repository)) + "\n"
                         + 'exec "$(cd "$(dirname "$0")" && pwd -P)/scripts/deploy-prod.sh" "$@"\n')
        launcher.chmod(0o700)
        record = destination / "source-commit"
        with record.open("x") as output:
            output.write(commit + "\n")
        record.chmod(0o600)
    except BaseException:
        shutil.rmtree(destination)
        raise
    return commit


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path, help="new private directory outside the checkout")
    args = parser.parse_args()
    def interrupted(number: int, _frame) -> None:
        raise SystemExit(128 + number)

    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, interrupted)
    commit = install(Path(__file__).resolve().parents[1], args.destination)
    print(f"Installed controller from {commit}; no stack was started")


if __name__ == "__main__":
    main()
