import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "seal-osv-candidate-snapshot.py"
SPEC = importlib.util.spec_from_file_location("seal_osv_candidate_snapshot", SCRIPT)
SEAL = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SEAL)


class CandidateOSVSnapshotTests(unittest.TestCase):
    def record(self, name, version, ids=(), ecosystem="PyPI"):
        output = {"package": {"ecosystem": ecosystem, "purl": f"pkg:pypi/{name}@{version}"}}
        if ids:
            output["vulnerabilities"] = [{"id": value} for value in ids]
        return output

    def test_keeps_explicit_empty_results_and_unions_findings_across_scan_sources(self):
        scan = {"results": [
            {"packages": [self.record("tool", "1", ["OSV-1"]), self.record("tool", "2")]},
            {"packages": [self.record("tool", "1"), self.record("tool", "1", ["OSV-2"])]},
        ]}
        results = SEAL.validate_results(SEAL.normalize_osv(scan, "PyPI"))
        self.assertEqual(results, {"pkg:pypi/tool@1": ["OSV-1", "OSV-2"], "pkg:pypi/tool@2": []})
        self.assertNotIn("pkg:pypi/tool@3", results)

    def test_refuses_rows_that_do_not_belong_to_the_selected_ecosystem(self):
        with self.assertRaises(ValueError):
            SEAL.normalize_osv({"results": [{"packages": [self.record("tool", "1", ecosystem="npm")]}]}, "PyPI")

    def test_refuses_malformed_advisory_rows_and_missing_purls(self):
        for row in [
            {"package": {"ecosystem": "PyPI"}},
            {"package": {"ecosystem": "PyPI", "purl": "pkg:pypi/tool@1"}, "vulnerabilities": [{}]},
        ]:
            with self.subTest(row=row), self.assertRaises(ValueError):
                SEAL.normalize_osv({"results": [{"packages": [row]}]}, "PyPI")
