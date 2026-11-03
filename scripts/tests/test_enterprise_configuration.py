"""Configuration handoff checks; these do not establish gateway behavior."""
from pathlib import Path
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]


class EnterpriseConfigurationTests(unittest.TestCase):
    def test_compose_no_outbound_and_billing_override(self):
        services = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())['services']
        override = yaml.safe_load((ROOT / 'infra/enterprise/install/enterprise.override.yml').read_text())['services']
        for name in ['api', 'worker', 'migrate']:
            self.assertEqual(services[name]['environment']['REGISTRY_NO_OUTBOUND'], '${REGISTRY_NO_OUTBOUND:-false}')
            self.assertEqual(override[name]['environment']['BILLING_ENABLED'], 'false')
        include = yaml.safe_load((ROOT / 'infra/enterprise/install/docker-compose.prod.yml').read_text())['include'][0]
        self.assertEqual(include['path'], ['../../../docker-compose.prod.yml', './enterprise.override.yml'])
        self.assertEqual(include['env_file'], '/dev/null')

    def test_helm_no_outbound_reaches_api_and_worker(self):
        values = yaml.safe_load((ROOT / 'infra/helm/swift-registry/values.yaml').read_text())
        self.assertIs(values['noOutbound'], False)
        helper = (ROOT / 'infra/helm/swift-registry/templates/_helpers.tpl').read_text()
        worker = (ROOT / 'infra/helm/swift-registry/templates/deployment-worker.yaml').read_text()
        self.assertIn('REGISTRY_NO_OUTBOUND: {{ .Values.noOutbound | quote }}', helper)
        self.assertIn('name: REGISTRY_NO_OUTBOUND, value: {{ .Values.noOutbound | quote }}', worker)
