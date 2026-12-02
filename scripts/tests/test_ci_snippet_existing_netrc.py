"""Protect runner-owned credentials when using generated Xcode Cloud scripts."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

FIXTURES = Path(__file__).resolve().parents[2] / "server/Tests/RegistryCoreTests/Fixtures/ci"


class XcodeCredentialTests(unittest.TestCase):
    def test_refuses_existing_netrc_before_configuring_swiftpm(self):
        for mode in ("netrcData", "registryToken"):
            for is_link in (False, True):
                with self.subTest(mode=mode, is_link=is_link), tempfile.TemporaryDirectory() as directory:
                    home = Path(directory)
                    netrc = home / ".netrc"
                    if is_link:
                        netrc.symlink_to("unused-target")
                    else:
                        netrc.write_bytes(b"# existing runner configuration")
                    result = subprocess.run(
                        ["/bin/sh", str(FIXTURES / f"xcodeCloud-{mode}.sh")],
                        cwd=home,
                        env={"HOME": directory, "CI_PRIMARY_REPOSITORY_PATH": directory, "PATH": ""},
                        capture_output=True, text=True, timeout=10,
                    )
                    self.assertEqual(result.returncode, 1)
                    self.assertIn("Existing .netrc", result.stderr)
                    self.assertEqual(list(home.iterdir()), [netrc])
                    if is_link:
                        self.assertEqual(os.readlink(netrc), "unused-target")
                    else:
                        self.assertEqual(netrc.read_bytes(), b"# existing runner configuration")
