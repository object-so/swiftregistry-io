import importlib.util
import json
from pathlib import Path
import unittest


SPEC = importlib.util.spec_from_file_location("ci_resources", Path(__file__).parents[1] / "ci-docker-resources.py")
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class CIResourceTests(unittest.TestCase):
    def test_scan_and_runtime_containers_are_in_owned_inventory(self):
        original = MODULE.docker
        self.addCleanup(setattr, MODULE, "docker", original)
        def listed(*args):
            if args[0] == "ps":
                return ["swiftregistry-42-7-1-scan-locks", "swiftregistry-42-7-1-runtime-web",
                        "swiftregistry-43-7-1-runtime-web", "production-web"]
            return []
        MODULE.docker = listed
        self.assertEqual(MODULE.inventory("42"), {(7, 1): {
            ("container", "swiftregistry-42-7-1-scan-locks"),
            ("container", "swiftregistry-42-7-1-runtime-web"),
        }})

    def test_current_container_reclamation_is_verified(self):
        state = {(2, 1): {("container", "owned")}}
        def remove(*args):
            self.assertEqual(args, ("container", "rm", "--force", "owned"))
            state.clear()
        MODULE.reclaim("current", "42", (2, 1), lambda _: state.copy(),
                       lambda *args: self.fail("No API needed for current cleanup"), remove)
        self.assertFalse(state)

    def test_inventory_excludes_other_repositories_and_production(self):
        original = MODULE.docker
        self.addCleanup(setattr, MODULE, "docker", original)
        def listed(*args):
            if args[0] == "buildx":
                if args[-1] == "{{json .}}":
                    return [
                        json.dumps({"Name": "swiftregistry-42-7-1", "Nodes": [{"Name": "swiftregistry-42-7-10"}]}),
                        json.dumps({"Name": "swiftregistry-43-7-1", "Nodes": []}),
                    ]
                return ["swiftregistry-42-7-1", "swiftregistry-42-7-10", "swiftregistry-43-7-1"]
            return ["swiftregistry-web:ci-42-7-1", "swiftregistry-web:prod", "swiftregistry-web:ci-43-7-1"]
        MODULE.docker = listed
        self.assertEqual(MODULE.inventory("42"), {(7, 1): {("builder", "swiftregistry-42-7-1"), ("image", "swiftregistry-web:ci-42-7-1")}})

    def test_stale_cleanup_preserves_active_and_current_attempts(self):
        state = {(1, 1): {("builder", "old")}, (2, 1): {("image", "active")}, (3, 1): {("image", "current")}}
        calls = []
        def remove(*args):
            calls.append(args)
            del state[(1, 1)]
        MODULE.reclaim("stale", "42", (3, 1), lambda _: state.copy(), lambda run, attempt, repo: run == 1, remove)
        self.assertEqual(calls, [("buildx", "rm", "--force", "old")])
        self.assertEqual(set(state), {(2, 1), (3, 1)})

    def test_current_cleanup_does_not_require_github_or_touch_other_attempt(self):
        state = {(1, 1): {("image", "old")}, (2, 1): {("image", "current")}}
        def remove(*args):
            self.assertEqual(args, ("image", "rm", "current"))
            del state[(2, 1)]
        def unexpected(*args):
            self.fail("Current cleanup must not require API access")
        MODULE.reclaim("current", "42", (2, 1), lambda _: state.copy(), unexpected, remove)
        self.assertEqual(set(state), {(1, 1)})

    def test_query_failure_never_deletes_and_remaining_resources_fail(self):
        resources = {(1, 1): {("image", "old")}}
        def unavailable(*args):
            raise OSError("API unavailable")
        with self.assertRaises(OSError):
            MODULE.reclaim("stale", "42", (2, 1), lambda _: resources, unavailable, lambda *args: self.fail("must not delete"))
        with self.assertRaises(RuntimeError):
            MODULE.reclaim("current", "42", (1, 1), lambda _: resources, unavailable, lambda *args: None)


if __name__ == "__main__":
    unittest.main()
