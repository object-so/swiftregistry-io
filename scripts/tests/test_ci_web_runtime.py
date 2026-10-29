import importlib.util
from pathlib import Path
import unittest


spec = importlib.util.spec_from_file_location("web_runtime", Path(__file__).resolve().parents[1] / "ci-web-runtime.py")
runtime = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runtime)


class WebRuntimeTests(unittest.TestCase):
    def test_fixture_preserves_source_health_and_has_no_host_data_or_network(self):
        health = {"test": ["CMD", "node", "-e", "fixture"], "interval": "10s", "timeout": "5s", "retries": 20}
        result = runtime.fixture("owned-image", "swiftregistry-42-7-1", ["42", "7", "1"], health, "app.example.invalid", "api")
        service = result["services"]["web"]
        self.assertEqual(service["healthcheck"], health)
        self.assertEqual(service["network_mode"], "none")
        self.assertTrue(service["read_only"])
        self.assertEqual(service["cpus"], 1)
        self.assertEqual(service["mem_limit"], "768m")
        self.assertEqual(service["labels"]["swiftregistry.repository_id"], "42")
        for key in ["volumes", "ports", "env_file", "secrets", "user", "command", "entrypoint"]:
            self.assertNotIn(key, service)

    def test_shell_healthcheck_cannot_masquerade_as_exec_check(self):
        with self.assertRaises(ValueError):
            runtime.fixture("image", "prefix", ["42", "7", "1"], {"test": ["CMD-SHELL", "node -e fixture"]}, "app", "api")

    def test_credentials_or_non_http_urls_are_rejected(self):
        for value in ["file:///private", "https://user:secret@example.invalid", "https://example.invalid?secret=fixture"]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                runtime.host(value)
        self.assertEqual(runtime.host("https://app.example.invalid"), "app.example.invalid")


if __name__ == "__main__":
    unittest.main()
