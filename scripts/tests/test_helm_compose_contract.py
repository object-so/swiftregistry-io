"""The Helm chart and the airgap image list must track the production Compose file."""
from pathlib import Path
import re
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]
CHART = ROOT / 'infra/helm/swift-registry'
SERVICES = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())['services']


def table(path, heading):
    section = path.read_text().split(heading + '\n', 1)[1].split('\n## ', 1)[0]
    rows = [[cell.strip() for cell in line.strip('|').split('|')] for line in section.splitlines() if line.startswith('|')]
    return rows[2:]


def chart_variables(template):
    """Names in the deployment and every helper it includes; read statically because CI lint has no helm."""
    helpers = (CHART / 'templates/_helpers.tpl').read_text()
    defines = dict(re.findall(r'\{\{- define "([^"]+)" -\}\}\n(.*?)(?=\{\{- define |\Z)', helpers, re.S))
    pending, seen, names = [(CHART / 'templates' / template).read_text()], set(), set()
    while pending:
        text = pending.pop()
        names.update(re.findall(r'(?:^|name: )([A-Z][A-Z0-9_]+)(?=[:,]|$)', text, re.M))
        for helper in set(re.findall(r'include "([^"]+)"', text)) - seen:
            seen.add(helper)
            pending.append(defines[helper])
    return names


class HelmComposeContractTests(unittest.TestCase):
    def test_workload_contract_matches_compose_or_is_excluded(self):
        excluded = {'API': set(), 'Worker': set(), 'Web': set()}
        for name, targets, reason in table(CHART / 'README.md', '## Compose 환경 변수와의 차이'):
            self.assertTrue(reason, name)
            for target in targets.split(', '):
                excluded[target].add(name.strip('`'))
        for service, target in (('api', 'API'), ('worker', 'Worker'), ('web', 'Web')):
            with self.subTest(service=service):
                compose = set(SERVICES[service]['environment'])
                chart = chart_variables(f'deployment-{service}.yaml')
                self.assertEqual(compose - chart - excluded[target], set(), 'neither in the chart nor excluded')
                self.assertEqual(excluded[target] - (compose - chart), set(), 'stale exclusion')

        api = (CHART / 'templates/deployment-api.yaml').read_text()
        worker = (CHART / 'templates/deployment-worker.yaml').read_text()
        health = SERVICES['api']['healthcheck']
        path = '/' + health['test'][-1].rsplit('/', 1)[1]
        self.assertIn('readinessProbe: {httpGet: {path: %s, port: http}, timeoutSeconds: %s}'
                      % (path, health['timeout'].rstrip('s')), api)
        self.assertIn('/api/healthz', SERVICES['web']['healthcheck']['test'][-1])
        self.assertIn('readinessProbe: {httpGet: {path: /api/healthz, port: http}}',
                      (CHART / 'templates/deployment-web.yaml').read_text())
        self.assertNotIn('healthcheck', SERVICES['worker'])
        self.assertNotIn('Probe:', worker)

    def test_airgap_image_list_matches_compose_and_helm(self):
        values = yaml.safe_load((CHART / 'values.yaml').read_text())
        listed, used = [], set()
        for services, keys, _ in table(ROOT / 'infra/enterprise/airgap/README.md', '## 이미지·서비스 목록의 정본'):
            services = services.split(' / ')
            listed += services
            pins = {SERVICES[name]['image'] for name in services if 'build' not in SERVICES[name]}
            chart = set()
            for key in keys.strip('`').split('` / `'):
                used.add(key)
                section, name = key.split('.')
                chart.add(values[section][name])
            self.assertEqual(chart, pins or {''}, services)
        self.assertEqual(sorted(listed), sorted(SERVICES))
        self.assertEqual(used, {'images.' + name for name in values['images']} | {'web.image'})


if __name__ == '__main__':
    unittest.main()
