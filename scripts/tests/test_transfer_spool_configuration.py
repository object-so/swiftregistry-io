import json
from pathlib import Path
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]


class TransferSpoolConfigurationTests(unittest.TestCase):
    def test_compose_is_opt_in_and_worker_mount_is_read_only(self):
        compose = yaml.safe_load((ROOT / "docker-compose.prod.yml").read_text())
        services = compose["services"]
        destination = "/var/lib/swiftregistry/transfers"
        mount = f"transfer_spool:{destination}"
        for name in ("caddy", "api", "worker"):
            self.assertEqual(services[name]["environment"]["REGISTRY_TRANSFER_CAPTURE"], "$" + "{REGISTRY_TRANSFER_CAPTURE:-false}")
        self.assertIn(mount, services["caddy"]["volumes"])
        self.assertIn(mount, services["caddy-volume-init"]["volumes"])
        self.assertIn(mount + ":ro", services["worker"]["volumes"])
        self.assertEqual(services["worker"]["group_add"], ["10001"])
        self.assertEqual(services["worker"]["depends_on"]["caddy-volume-init"]["condition"], "service_completed_successfully")
        self.assertEqual(services["caddy"]["environment"]["REGISTRY_TRANSFER_LOG_FILE"], destination + "/deliveries.log")

    def test_helm_requires_opt_in_to_an_existing_claim(self):
        chart = ROOT / "infra/helm/swift-registry"
        values = yaml.safe_load((chart / "values.yaml").read_text())
        self.assertEqual(values["transferSpool"]["existingClaim"], "")
        schema = json.loads((chart / "values.schema.json").read_text())
        self.assertFalse(schema["properties"]["transferSpool"]["additionalProperties"])
        gateway = (chart / "templates/gateway.yaml").read_text()
        worker = (chart / "templates/deployment-worker.yaml").read_text()
        self.assertIn("strategy: {type: Recreate}", gateway)
        for text in (gateway, worker):
            self.assertIn("claimName: {{ .Values.transferSpool.existingClaim | quote }}", text)
        self.assertIn("mountPath: /var/lib/swiftregistry/transfers, readOnly: true", worker)
