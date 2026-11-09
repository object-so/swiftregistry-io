import pathlib
import re
import unittest

CADDYFILE = pathlib.Path(__file__).resolve().parents[2] / 'infra/caddy/Caddyfile'


class CaddyLogRedactionTests(unittest.TestCase):
    def test_secret_bearing_fields_are_filtered(self):
        snippet = re.search(r'^\(redact_log_fields\) \{\n(.*?)^\}', CADDYFILE.read_text(), re.S | re.M).group(1)
        for line in ['request>headers>Authorization delete', 'request>headers>Cookie delete',
                     'request>headers>X-Csrf-Token delete', 'resp_headers>Set-Cookie delete',
                     'request>uri regexp "\\?.*$" ""', 'resp_headers>Location delete']:
            self.assertIn(line, snippet)
        self.assertNotIn('resp_headers>Location regexp', snippet)


if __name__ == '__main__':
    unittest.main()
