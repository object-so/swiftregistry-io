"""Social credentials reach only the HTTP API and remain opt-in/file-backed."""
from pathlib import Path
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]


class SocialLoginConfigurationTests(unittest.TestCase):
    def test_only_api_receives_social_configuration(self):
        services = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())['services']
        api = services['api']
        for provider in ['GITHUB', 'GOOGLE']:
            prefix = 'SOCIAL_' + provider
            self.assertEqual(api['environment'][prefix + '_ENABLED'], '${' + prefix + '_ENABLED:-false}')
            self.assertEqual(api['environment'][prefix + '_CLIENT_SECRET_FILE'], '${' + prefix + '_CLIENT_SECRET_FILE:-}')
            self.assertNotIn(prefix + '_CLIENT_SECRET', api['environment'])
        self.assertIn('${SOCIAL_SECRETS_DIR:-./infra/mail/disabled}:/run/social:ro', api['volumes'])
        for name, service in services.items():
            if name != 'api':
                self.assertFalse(any(key.startswith('SOCIAL_') for key in service.get('environment', {})), name)

    def test_example_keeps_credentials_empty_and_providers_disabled(self):
        values = dict(line.split('=', 1) for line in (ROOT / '.env.prod.example').read_text().splitlines()
                      if '=' in line and not line.lstrip().startswith('#'))
        for provider in ['GITHUB', 'GOOGLE']:
            prefix = 'SOCIAL_' + provider
            self.assertEqual(values[prefix + '_ENABLED'], 'false')
            self.assertEqual(values[prefix + '_CLIENT_ID'], '')
            self.assertEqual(values[prefix + '_CLIENT_SECRET_FILE'], '')


if __name__ == '__main__':
    unittest.main()
