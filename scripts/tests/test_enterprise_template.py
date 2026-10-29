"""Keep the install template archive-safe without drifting from canonical inputs."""
import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class EnterpriseTemplateTests(unittest.TestCase):
    def test_template_is_regular_and_matches_canonical_inputs(self):
        template = ROOT / 'infra/enterprise/install/.env.prod.example'
        self.assertFalse(template.is_symlink(), 'source image archives reject symlinks')
        self.assertTrue(template.is_file())
        self.assertEqual(
            hashlib.sha256(template.read_bytes()).hexdigest(),
            hashlib.sha256((ROOT / '.env.prod.example').read_bytes()).hexdigest(),
        )
