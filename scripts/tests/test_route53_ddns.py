"""Route 53 DDNS contract using local curl and AWS CLI doubles."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "route53-ddns.sh"
PRIMARY = "https://api.ipify.org"
SECONDARY = "https://ifconfig.me/ip"
CURRENT = "192.0.2.10"
STALE = "192.0.2.20"
MAIN = "registry.example.test"
OTHER = "registry.example.net"
ZONES = f"ZTEST1={MAIN}\nZTEST2={OTHER}"

MOCK = r'''import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parent
state = json.loads((root / "fixture.json").read_text())
tool, args = Path(sys.argv[0]).name, sys.argv[1:]
with (root / "calls.jsonl").open("a") as output:
    output.write(json.dumps([tool, args]) + "\n")

if tool == "curl":
    code, response = state["providers"][args[-1]]
elif args[:2] == ["route53", "list-resource-record-sets"]:
    zone = args[args.index("--hosted-zone-id") + 1]
    query = args[args.index("--query") + 1]
    code, response = state["records"][zone][query]
elif args[:2] == ["route53", "change-resource-record-sets"]:
    zone = args[args.index("--hosted-zone-id") + 1]
    code = state["change_status"].get(zone, 0)
    response = "fixture change rejected" if code else "/change/fixture"
else:
    sys.exit(f"unexpected call: {tool} {args}")
print(response, file=sys.stderr if code and tool == "aws" else sys.stdout)
sys.exit(code)
'''


def record_query(name):
    return f"ResourceRecordSets[?Name=='{name}.' && Type=='A'].[TTL,ResourceRecords[].Value]"


def lookup(zone, name):
    return ["aws", ["route53", "list-resource-record-sets", "--hosted-zone-id", zone,
                    "--query", record_query(name), "--output", "text"]]


def upsert(name, ttl):
    return {"Action": "UPSERT", "ResourceRecordSet": {
        "Name": name, "Type": "A", "TTL": ttl, "ResourceRecords": [{"Value": CURRENT}],
    }}


class Route53DDNSTests(unittest.TestCase):
    def run_ddns(self, records, *, zones=f"ZTEST1={MAIN}", providers=None, change_status=None, **env):
        with tempfile.TemporaryDirectory(prefix="route53-ddns-") as directory:
            root = Path(directory)
            for name in ("curl", "aws"):
                executable = root / name
                executable.write_text(f"#!{sys.executable}\n" + MOCK)
                executable.chmod(0o755)
            (root / "fixture.json").write_text(json.dumps({
                "providers": providers or {PRIMARY: (0, CURRENT), SECONDARY: (0, CURRENT)},
                "records": {
                    zone: {record_query(name): reply for name, reply in replies.items()}
                    for zone, replies in records.items()
                },
                "change_status": change_status or {},
            }))
            calls = root / "calls.jsonl"
            calls.touch()
            process = subprocess.run(
                ["bash", str(SCRIPT)], cwd=root, text=True, capture_output=True, timeout=10,
                env={"PATH": f"{root}{os.pathsep}{os.defpath}", "HOME": str(root),
                     "DDNS_ZONES": zones, **env},
            )
            return process, [json.loads(line) for line in calls.read_text().splitlines()]

    def assert_ddns_calls(self, calls, *expected):
        curl_calls = [
            ["curl", ["-4", "-fsS", "--noproxy", "*", "--max-time", "10", source]]
            for source in (PRIMARY, SECONDARY)
        ]
        normalized_calls = []
        for tool, args in calls:
            if tool == "aws" and args[:2] == ["route53", "change-resource-record-sets"]:
                index = args.index("--change-batch") + 1
                args[index] = json.loads(args[index])
            normalized_calls.append([tool, args])
        self.assertEqual(normalized_calls, [*curl_calls, *expected])

    def change(self, zone, *records):
        return ["aws", ["route53", "change-resource-record-sets", "--hosted-zone-id", zone,
                        "--change-batch", {"Comment": "swiftregistry ddns", "Changes": list(records)},
                        "--query", "ChangeInfo.Id", "--output", "text"]]

    def test_missing_zones_stops_before_external_calls(self):
        process, calls = self.run_ddns({}, zones="")
        self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
        self.assertIn("DDNS_ZONES 필요", process.stderr)
        self.assertEqual(calls, [])

    def test_provider_failure_invalid_address_or_disagreement_blocks_aws(self):
        cases = (
            ((7, ""), (0, CURRENT), "1차 IP 조회 실패"),
            ((0, CURRENT), (7, ""), "2차 IP 조회 실패"),
            ((0, CURRENT), (0, "2001:db8::1"), "2차 IP 조회 실패"),
            ((0, "999.0.2.10"), (0, "999.0.2.10"), "1차 IP 조회 실패"),
            ((0, CURRENT), (0, STALE), "두 제공자의 응답이 다르다"),
        )
        for primary, secondary, message in cases:
            with self.subTest(primary=primary, secondary=secondary):
                process, calls = self.run_ddns(
                    {"ZTEST1": {MAIN: (0, "")}}, providers={PRIMARY: primary, SECONDARY: secondary},
                )
                self.assert_ddns_calls(calls)
                self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
                self.assertIn(message, process.stdout)

    def test_failed_transfer_with_an_address_in_its_body_blocks_aws(self):
        process, calls = self.run_ddns(
            {"ZTEST1": {MAIN: (0, "")}}, providers={PRIMARY: (18, CURRENT), SECONDARY: (18, CURRENT)},
        )
        self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
        self.assert_ddns_calls(calls)

    def test_failed_lookup_is_not_reported_as_current(self):
        process, _ = self.run_ddns({"ZTEST1": {MAIN: (254, "AccessDenied")}})
        self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
        self.assertNotIn("이미 최신", process.stdout)

    def test_current_address_and_ttl_skip_writes(self):
        process, calls = self.run_ddns(
            {"ZTEST1": {MAIN: (0, f"60\t\n{CURRENT}\t")}},
            providers={PRIMARY: (0, f" {CURRENT}\r\n"), SECONDARY: (0, CURRENT)},
        )
        self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
        self.assertIn("모든 영역이 이미 최신", process.stdout)
        self.assert_ddns_calls(calls, lookup("ZTEST1", MAIN))

    def test_zone_batches_only_upsert_missing_or_changed_records(self):
        missing, multiple, wrong_ttl = ("new.example.test", "multi.example.test", "ttl.example.test")
        process, calls = self.run_ddns(
            {"ZTEST1": {
                MAIN: (0, f"120\t{CURRENT}"),
                missing: (0, ""),
                multiple: (0, f"120\t{CURRENT}\t{STALE}"),
                wrong_ttl: (0, f"60\t{CURRENT}"),
            }, "ZTEST2": {OTHER: (0, f"120\t{STALE}")}},
            zones=f"ZTEST1={MAIN},{missing},{multiple},{wrong_ttl}\nZTEST2={OTHER}", TTL="120",
        )
        self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
        self.assertIn("갱신 완료", process.stdout)
        self.assert_ddns_calls(
            calls, lookup("ZTEST1", MAIN), lookup("ZTEST1", missing),
            lookup("ZTEST1", multiple), lookup("ZTEST1", wrong_ttl),
            self.change("ZTEST1", upsert(missing, 120), upsert(multiple, 120), upsert(wrong_ttl, 120)),
            lookup("ZTEST2", OTHER), self.change("ZTEST2", upsert(OTHER, 120)),
        )

    def test_dry_run_one_reports_changes_without_writing(self):
        process, calls = self.run_ddns({"ZTEST1": {MAIN: (0, "")}}, DRY_RUN="1")
        self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
        self.assertIn("갱신 대상이 있었으나 전송하지 않았다", process.stdout)
        self.assertNotIn("이미 최신", process.stdout)
        batches = [json.loads(line) for line in process.stdout.splitlines() if line.lstrip().startswith("{")]
        self.assertEqual(batches, [{"Comment": "swiftregistry ddns", "Changes": [upsert(MAIN, 60)]}])
        self.assert_ddns_calls(calls, lookup("ZTEST1", MAIN))

    def test_dry_run_zero_and_false_warn_and_write(self):
        for flag in ("0", "false"):
            with self.subTest(flag=flag):
                process, calls = self.run_ddns({"ZTEST1": {MAIN: (0, "")}}, DRY_RUN=flag)
                self.assertEqual(process.returncode, 0, process.stdout + process.stderr)
                self.assertIn(f"WARN: DRY_RUN={flag}", process.stdout)
                self.assert_ddns_calls(calls, lookup("ZTEST1", MAIN), self.change("ZTEST1", upsert(MAIN, 60)))

    def test_lookup_failure_skips_record_but_processes_remaining_records(self):
        sibling = "sibling.example.test"
        process, calls = self.run_ddns(
            {"ZTEST1": {MAIN: (254, "AccessDenied"), sibling: (0, "")}, "ZTEST2": {OTHER: (0, "")}},
            zones=f"ZTEST1={MAIN},{sibling} ZTEST2={OTHER}",
        )
        self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
        self.assertIn(f"{MAIN} 레코드 조회 실패", process.stdout)
        self.assertIn("AccessDenied", process.stdout)
        self.assert_ddns_calls(
            calls, lookup("ZTEST1", MAIN), lookup("ZTEST1", sibling), self.change("ZTEST1", upsert(sibling, 60)),
            lookup("ZTEST2", OTHER), self.change("ZTEST2", upsert(OTHER, 60)),
        )

    def test_upsert_failure_exits_nonzero_after_attempting_later_zone(self):
        process, calls = self.run_ddns(
            {"ZTEST1": {MAIN: (0, "")}, "ZTEST2": {OTHER: (0, "")}},
            zones=ZONES, change_status={"ZTEST1": 254},
        )
        self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
        self.assertIn("영역 ZTEST1 갱신 실패", process.stdout)
        self.assertIn("fixture change rejected", process.stderr)
        self.assert_ddns_calls(
            calls, lookup("ZTEST1", MAIN), self.change("ZTEST1", upsert(MAIN, 60)),
            lookup("ZTEST2", OTHER), self.change("ZTEST2", upsert(OTHER, 60)),
        )

    def test_malformed_zone_entries_fail_without_skipping_valid_zone(self):
        process, calls = self.run_ddns(
            {"ZTEST1": {MAIN: (0, "")}}, zones=f"missing-equals =empty-zone ZEMPTY= ZTEST1={MAIN}",
        )
        self.assertEqual(process.returncode, 1, process.stdout + process.stderr)
        self.assertEqual(process.stdout.count("DDNS_ZONES 항목 형식 오류"), 3)
        self.assert_ddns_calls(calls, lookup("ZTEST1", MAIN), self.change("ZTEST1", upsert(MAIN, 60)))
