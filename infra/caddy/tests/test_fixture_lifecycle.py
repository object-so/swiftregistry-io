"""Fault injection for the local fixture driver; never calls a real Docker daemon."""
import contextlib
import io
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch
import uuid

DRIVER = Path(__file__).with_name("run-public-incidents.py").resolve()


class DockerFaults:
    def __init__(self, *, client_fails=False, start_fails=False, cleanup_fails=False):
        self.client_fails = client_fails
        self.start_fails = start_fails
        self.cleanup_fails = cleanup_fails
        self.created = []
        self.removed = []
        self.network_removed = False
        self.running = set()
        self.forced = []

    def __call__(self, args, **kwargs):
        cmd = args[1:]
        code, out = 0, ""
        if cmd[:2] == ["network", "rm"]:
            self.network_removed = True
            if self.running:
                code = 1
        elif cmd[0] == "rm":
            cid = cmd[-1]
            if cid in self.running and "--force" not in cmd:
                code = 1
            else:
                self.removed.append(cid)
                self.running.discard(cid)
                if "--force" in cmd:
                    self.forced.append(cid)
        elif cmd[0] == "logs":
            out = "fixture-ready api fixture-ready web serving initial configuration"
        elif cmd[0] == "stop":
            if self.cleanup_fails and cmd[-1] == self.created[-1]:
                code = 1
            else:
                self.running.discard(cmd[-1])
        elif cmd[0] == "start":
            if self.start_fails:
                code = 1
            else:
                self.running.add(cmd[-1])
        elif cmd[0] == "create" or (cmd[0] == "run" and "-d" in cmd):
            cid = str(len(self.created) + 1) * 64
            self.created.append(cid)
            out = cid
            if cmd[0] == "run" and self.start_fails:
                code = 1  # Docker allocated a container but could not start it.
        elif any("caddy adapt" in x for x in cmd):
            out = json.dumps({"apps": {"http": {"servers": {"srv0": {"routes": []}}}}})
        elif any("caddy validate" in x for x in cmd):
            pass
        elif cmd[-1] == "version":
            out = "v2.11.4"
        elif cmd[0] == "run":
            code = 1 if self.client_fails else 0
        result = subprocess.CompletedProcess(args, code, out, "intentional injected fault" if code else "")
        if kwargs.get("check"):
            result.check_returncode()
        return result


class FixtureLifecycleTests(unittest.TestCase):
    def execute(self, faults, optimize=0):
        label = "caddy-driver-fault-" + uuid.uuid4().hex[:10]
        self.evidence = DRIVER.parents[3] / ".agent" / label / "evidence.json"
        with patch.object(sys, "argv", [str(DRIVER), label]), patch("subprocess.run", side_effect=faults), contextlib.redirect_stdout(io.StringIO()):
            exec(compile(DRIVER.read_text(), str(DRIVER), "exec", optimize=optimize),
                 {"__name__": "__main__", "__file__": str(DRIVER)})

    def test_optimized_client_failure_cannot_create_success_evidence(self):
        faults = DockerFaults(client_fails=True)
        with self.assertRaises(Exception):
            self.execute(faults, optimize=1)
        self.assertFalse(self.evidence.exists())

    def test_failed_start_still_removes_allocated_container(self):
        faults = DockerFaults(start_fails=True)
        with self.assertRaises(Exception):
            self.execute(faults)
        self.assertEqual(faults.removed, faults.created)
        self.assertTrue(faults.network_removed)

    def test_cleanup_failure_still_attempts_all_owned_resources(self):
        faults = DockerFaults(cleanup_fails=True)
        with self.assertRaises(Exception):
            self.execute(faults)
        self.assertCountEqual(faults.removed, faults.created)
        self.assertIn(faults.created[-1], faults.forced)
        self.assertFalse(faults.running)
        self.assertTrue(faults.network_removed)
        self.assertFalse(self.evidence.exists())


if __name__ == "__main__":
    unittest.main()
