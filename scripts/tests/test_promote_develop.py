"""promote-develop.sh refuses anything but the exact verified SHA."""

import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
A, B, C = "a" * 40, "b" * 40, "c" * 40


class PromoteTests(unittest.TestCase):
    def run_script(self, *args, develop=B, main=A, ci="success", ancestor=True):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "log"
            def stub(name, body):
                path = Path(tmp) / name
                path.write_text("#!/bin/bash\n" + body)
                path.chmod(path.stat().st_mode | stat.S_IEXEC)
            stub("git", f'''echo "$*" >> {log}
case "$1" in
  ls-remote) case "$4" in *develop) echo "{develop}	x";; *) if grep -q "^push" {log}; then echo "{develop}	x"; else echo "{main}	x"; fi;; esac;;
  merge-base) {"exit 0" if ancestor else "exit 1"};;
esac
''')
            stub("gh", f'''case "$2" in
  *jobs*|--paginate) echo "{ci}";;
  *) printf '7\\t1\\n';;
esac
''')
            env = dict(os.environ, PATH=f"{tmp}:{os.environ['PATH']}")
            result = subprocess.run(["bash", str(ROOT / "scripts/promote-develop.sh"), *args], env=env, capture_output=True, text=True)
            return result.returncode, (log.read_text() if log.exists() else "")

    def test_dry_run_never_pushes(self):
        code, log = self.run_script(B)
        self.assertEqual(code, 0)
        self.assertNotIn("push", log)

    def test_execute_pushes_exact_sha(self):
        code, log = self.run_script("--execute", B)
        self.assertEqual(code, 0)
        self.assertIn(f"push origin {B}:refs/heads/main", log)
        self.assertNotIn("--force", log)

    def test_refusals_never_push(self):
        for kwargs in ({"develop": C}, {"ci": "failure"}, {"ci": ""}, {"ancestor": False}):
            code, log = self.run_script("--execute", B, **kwargs)
            self.assertNotEqual(code, 0, kwargs)
            self.assertNotIn("push", log, kwargs)

    def test_short_sha_rejected(self):
        self.assertNotEqual(self.run_script("--execute", "abc")[0], 0)


if __name__ == "__main__":
    unittest.main()
