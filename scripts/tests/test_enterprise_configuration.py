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

    def test_compose_worker_delivery_settings_match_api(self):
        services = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())['services']
        api = services['api']['environment']
        worker = services['worker']
        env = worker['environment']
        self.assertIn('token_hash_pepper', worker['secrets'])
        self.assertEqual(env['TOKEN_HASH_PEPPER_FILE'], '/run/secrets/token_hash_pepper')
        self.assertIn('${SECRET_FILE_TOKEN_HASH_PEPPER:-}', env['SECRETS_REV'])
        self.assertEqual(env['MAIL_PROVIDER'], '${MAIL_PROVIDER:-disabled}')
        for key in ('MAIL_PROVIDER', 'MAIL_FROM', 'APP_ORIGIN', 'SMTP_HOST', 'SMTP_PORT',
                    'SMTP_TLS', 'SMTP_USERNAME', 'SMTP_USERNAME_FILE', 'SMTP_PASSWORD_FILE',
                    'SES_REGION', 'SES_ACCESS_KEY_ID_FILE', 'SES_SECRET_ACCESS_KEY_FILE'):
            self.assertEqual(env[key], api[key], key)
        self.assertIn('${MAIL_SECRETS_DIR:-./infra/mail/disabled}:/run/mail:ro', worker['volumes'])

    def test_helm_worker_projects_token_pepper(self):
        worker = (ROOT / 'infra/helm/swift-registry/templates/deployment-worker.yaml').read_text()
        self.assertIn('name: TOKEN_HASH_PEPPER_FILE, value: /run/secrets/token_hash_pepper', worker)
        self.assertIn('key: {{ .Values.secretKeys.tokenHashPepper | quote }}, path: token_hash_pepper', worker)
        self.assertIn('name: credentials, mountPath: /run/secrets, readOnly: true', worker)
