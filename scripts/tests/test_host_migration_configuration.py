"""Keep the optional legacy recovery window aligned across API and web builds."""
from pathlib import Path
import json
import re
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]


class HostMigrationConfigurationTests(unittest.TestCase):
    def test_registry_management_matches_server_routes(self):
        # Direct registrations and InvitationController's routes.grouped("api").
        prefixes = set()
        for source in (ROOT / 'server/Sources/RegistryAPI').rglob('*.swift'):
            swift = source.read_text()
            paths = re.findall(r'\.(?:grouped|get|post|put|patch|delete|on)\(\s*(?:\.\w+,\s*)?"api",\s*"([^"]+)"(?:,\s*"([^"]+)")?', swift)
            for root, child in paths:
                if (root, child) == ('publish', 'trusted'):
                    continue  # Exchange audience uses registryBaseURL().
                prefixes.add(root + '/' + child if root == 'status' else root)
            prefixes.update(re.findall(r'\bapi\.(?:get|post|put|patch|delete)\("([^"]+)"', swift))

        registry = (ROOT / 'infra/caddy/Caddyfile').read_text().split('{$REGISTRY_HOST} {', 1)[1].split('\n}', 1)[0]
        matcher = re.search(r'(?m)^\s*@management path (.+)$', registry)
        self.assertIsNotNone(matcher)
        self.assertCountEqual(matcher.group(1).split(),
                              ['/api/' + prefix + suffix for prefix in prefixes for suffix in ('', '/*')])
        self.assertIn('respond @management 404', registry)
        # The Helm chart ships its own copy of the registry block.
        helm = (ROOT / 'infra/helm/swift-registry/files/Caddyfile').read_text()
        self.assertEqual(re.search(r'(?m)^\s*@management path (.+)$', helm).group(1), matcher.group(1))

    def test_operator_origin_is_explicit_and_shared_without_enabling_host_transition(self):
        services = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())['services']
        for service in ['caddy', 'api', 'web']:
            self.assertEqual(services[service]['environment']['ADMIN_ORIGIN'], '${ADMIN_ORIGIN:-}')
        edge = (ROOT / 'infra/caddy/hosts/split.caddy').read_text()
        self.assertIn("@operator_ready expression {env.ADMIN_ORIGIN} == 'https://{$ADMIN_HOST}'", edge)
        self.assertIn('reverse_proxy @operator_api api:8080', edge)
        self.assertIn('import security_headers no-referrer', edge)
        pattern = re.search(r'@operator_api path_regexp operator_api (\S+)', edge)
        self.assertIsNotNone(pattern)
        for path in ['/audit', '/release', '/payment', '/payment/reconcile', '/csrf', '/passkey/options', '/passkey', '/invitation/verify', '/invitation/complete', '/me', '/logout', '/action/options', '/action']:
            self.assertRegex('/api/operator/auth' + path, pattern.group(1))
        for route in ['trusted-publishers', 'supply-chain/candidates']:
            prefix = '/api/operator/auth/' + route + '/'
            self.assertRegex(prefix + 'abc', pattern.group(1))
            for suffix in ['', 'abc/', 'abc/extra']:
                self.assertNotRegex(prefix + suffix, pattern.group(1))
        self.assertNotIn('/api/auth/me', edge.split('{$ADMIN_HOST} {', 1)[1])
        self.assertIn('only disabled is deployable now', (ROOT / 'scripts/deploy-prod.sh').read_text())

    def test_helm_original_rp_is_shared_by_api_and_migration(self):
        chart = ROOT / 'infra/helm/swift-registry'
        values = yaml.safe_load((chart / 'values.yaml').read_text())
        self.assertEqual(values['api']['existingPasskeyRPID'], '')
        schema = json.loads((chart / 'values.schema.json').read_text())['properties']['api']
        self.assertEqual(schema['properties']['existingPasskeyRPID']['type'], 'string')
        self.assertEqual(schema['properties']['existingPasskeyRPID']['maxLength'], 253)
        self.assertIn('existingPasskeyRPID', schema['required'])
        helpers = (chart / 'templates/_helpers.tpl').read_text()
        self.assertIn('PASSKEY_EXISTING_RP_ID: {{ .Values.api.existingPasskeyRPID | quote }}', helpers)
        for name in ['deployment-api.yaml', 'job-migrate.yaml']:
            self.assertIn('swift-registry.apiConfigName', (chart / 'templates' / name).read_text())

    def test_original_passkey_rp_reaches_both_migration_and_api(self):
        services = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())['services']
        for service in ['migrate', 'api']:
            self.assertEqual(services[service]['environment']['PASSKEY_EXISTING_RP_ID'], '${PASSKEY_EXISTING_RP_ID:-}')

    def test_runtime_and_build_receive_the_same_explicit_window(self):
        services = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())['services']
        dockerfile = (ROOT / 'infra/docker/web.Dockerfile').read_text()
        for key in ['LEGACY_APP_ORIGIN', 'LEGACY_APP_ORIGIN_UNTIL']:
            value = '${' + key + ':-}'
            self.assertEqual(services['api']['environment'][key], value)
            self.assertEqual(services['web']['build']['args']['NEXT_PUBLIC_' + key], value)
            self.assertIn('ARG NEXT_PUBLIC_' + key + '=', dockerfile)
            self.assertIn('ENV NEXT_PUBLIC_' + key + '=$NEXT_PUBLIC_' + key, dockerfile)

    def test_examples_do_not_activate_recovery_or_change_the_current_primary(self):
        for name in ['.env.prod.example', 'infra/enterprise/install/.env.prod.example']:
            with self.subTest(name=name):
                values = dict(line.split('=', 1) for line in (ROOT / name).read_text().splitlines()
                              if '=' in line and not line.lstrip().startswith('#'))
                self.assertEqual(values['LEGACY_APP_ORIGIN'], '')
                self.assertEqual(values['LEGACY_APP_ORIGIN_UNTIL'], '')
                self.assertEqual(values['PASSKEY_EXISTING_RP_ID'], '')
                self.assertEqual(values['HOST_MIGRATION_PROFILE'], 'disabled')
                self.assertEqual(values['APP_HOST'], 'app.swiftregistry.io')


if __name__ == '__main__':
    unittest.main()
