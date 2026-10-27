"""Exercise MinIO cleanup failure reporting without Docker or network."""
from pathlib import Path
import subprocess
import tempfile
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]

class MinioCITests(unittest.TestCase):
    def test_cleanup_surfaces_owned_resource_removal_failure(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        cleanup = script[script.index('cleanup() {'):script.index('trap cleanup EXIT')]
        with tempfile.TemporaryDirectory() as directory:
            for failed in [False, True]:
                with self.subTest(removal_failed=failed):
                    setup = 'made_consumer=true; made_minio=false; made_scanner=false; made_network=false; made_certs=false; made_scan=false; made_image=false; made_builder=false; prefix=fixture; context=' + directory + '/owned; mkdir "$context"; '
                    docker = 'docker() { return ' + ('1' if failed else '0') + '; }; '
                    result = subprocess.run(['bash', '-c', setup + docker + cleanup + '\ncleanup'], capture_output=True)
                    self.assertEqual(result.returncode != 0, failed, result.stderr)

    def test_scanner_command_has_a_finite_deadline(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        command = script[script.index('docker exec "$prefix-scanner" trivy image'):script.index('docker cp "$prefix-scanner:/tmp/report.json"')]
        self.assertIn('--timeout 5m', command)
        self.assertIn('--db-repository ghcr.io/aquasecurity/trivy-db:2', command)

    def test_build_has_an_owned_cache_and_an_always_cleanup(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        self.assertNotIn('docker build "', script)
        self.assertIn('docker buildx build --builder "$prefix-builder" --load', script)
        self.assertIn('docker buildx create --name "$prefix-builder"', script)
        cleanup = next(s for s in job['steps'] if s.get('name') == 'Reclaim current attempt resources')
        self.assertEqual(cleanup['if'], 'always()')
        self.assertIn('remaining', cleanup['with']['script'])
