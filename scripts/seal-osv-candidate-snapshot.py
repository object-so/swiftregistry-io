#!/usr/bin/env python3
"""Seal normalized results from a reviewed offline scan for the candidate worker."""
import argparse
import base64
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


MAX_PAYLOAD = 8 * 1024 * 1024
SIGNING_PREFIX = b"swiftregistry-osv-snapshot-v1\0"
P256_SPKI = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d03010703420004")
ADVISORY_ID = re.compile(r"[A-Za-z0-9_-]{1,200}")


def unique_keys(pairs):
    result = {}
    for name, value in pairs:
        if name in result:
            raise ValueError("duplicate snapshot key")
        result[name] = value
    return result


def utc_date(value):
    if not value.endswith("Z"):
        raise ValueError("timestamps must use the UTC Z suffix")
    return datetime.fromisoformat(value[:-1] + "+00:00")


def read_json(path):
    with path.open("rb") as stream:
        raw = stream.read(MAX_PAYLOAD + 1)
    if len(raw) > MAX_PAYLOAD:
        raise ValueError("result map exceeds the payload limit")
    return json.loads(raw, object_pairs_hook=unique_keys)


def normalize_osv(scan, ecosystem):
    if not isinstance(scan, dict) or not isinstance(scan.get("results"), list):
        raise ValueError("expected OSV-Scanner JSON results")
    output = {}
    for source in scan["results"]:
        if not isinstance(source, dict) or not isinstance(source.get("packages"), list):
            raise ValueError("scan source is missing its package list")
        for result in source["packages"]:
            if not isinstance(result, dict) or not isinstance(result.get("package"), dict):
                raise ValueError("scan result is missing package identity")
            package = result["package"]
            if package.get("ecosystem") != ecosystem or not isinstance(package.get("purl"), str):
                raise ValueError("scan includes packages outside the supplied database ecosystem or without PURLs")
            vulnerabilities = result.get("vulnerabilities", [])
            if not isinstance(vulnerabilities, list) or not all(
                    isinstance(item, dict) and isinstance(item.get("id"), str) for item in vulnerabilities):
                raise ValueError("scan contains an invalid advisory list")
            output.setdefault(package["purl"], []).extend(item["id"] for item in vulnerabilities)
    return output


def validate_results(results):
    if not isinstance(results, dict) or not results or len(results) > 100_000:
        raise ValueError("expected a nonempty map of scanned, versioned PURLs")
    for purl, identifiers in results.items():
        versioned = purl.split("?", 1)[0].split("#", 1)[0].split("@")
        if (not purl.startswith("pkg:") or len(versioned) != 2 or "/" not in versioned[0] or
                not versioned[1] or len(purl) > 512 or any(not 33 <= ord(ch) <= 126 for ch in purl)):
            raise ValueError("result map contains an invalid versioned PURL")
        if not isinstance(identifiers, list) or len(identifiers) > 10_000 or any(
                not isinstance(item, str) or not ADVISORY_ID.fullmatch(item) for item in identifiers):
            raise ValueError("result map contains an invalid advisory list")
        results[purl] = sorted(set(identifiers))
    return results


def database_digest(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        total = 0
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
            total += len(block)
    if total == 0:
        raise ValueError("database export is empty")
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--results", type=Path, help="Reviewed JSON map from scanned PURL to advisory IDs")
    source.add_argument("--osv-json", type=Path, help="Reviewed OSV-Scanner --offline --all-packages JSON")
    parser.add_argument("--ecosystem", help="Exact ecosystem of the offline export when using --osv-json")
    parser.add_argument("--database", type=Path, required=True, help="Exact offline database export used for those results")
    parser.add_argument("--data-updated-at", required=True, help="Verified database generation timestamp")
    parser.add_argument("--expires-at", required=True, help="Last time this result may be used")
    parser.add_argument("--key", type=Path, required=True, help="Approved P-256 PEM signing key")
    parser.add_argument("--output", type=Path, required=True, help="Path for the atomically replaced signed envelope")
    args = parser.parse_args()
    try:
        if bool(args.ecosystem) != bool(args.osv_json):
            raise ValueError("--ecosystem is required with --osv-json and applies only to that input")
        results = read_json(args.results or args.osv_json)
        if args.osv_json:
            results = normalize_osv(results, args.ecosystem)
        updated = utc_date(args.data_updated_at)
        expires = utc_date(args.expires_at)
        current = datetime.now(timezone.utc)
        if not updated <= current < expires:
            raise ValueError("snapshot generation must be current or past and its expiry must be in the future")

        payload = json.dumps({
            "version": 1,
            "dataUpdatedAt": args.data_updated_at,
            "expiresAt": args.expires_at,
            "databaseSHA256": database_digest(args.database),
            "results": validate_results(results),
        }, sort_keys=True, separators=(",", ":")).encode()
        if len(payload) > MAX_PAYLOAD:
            raise ValueError("encoded snapshot exceeds the payload limit")
        public_key = subprocess.run(
            ["openssl", "pkey", "-in", str(args.key), "-pubout", "-outform", "DER"],
            capture_output=True, check=True,
        ).stdout
        if len(public_key) != 91 or not public_key.startswith(P256_SPKI):
            raise ValueError("signing key must be P-256")
        signature = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", str(args.key)],
            input=SIGNING_PREFIX + payload, capture_output=True, check=True,
        ).stdout
        if not 8 <= len(signature) <= 72 or signature[0] != 0x30:
            raise ValueError("signing key must produce a P-256 DER signature")
        envelope = {
            "payload": base64.b64encode(payload).decode(),
            "signature": base64.b64encode(signature).decode(),
        }
        with tempfile.NamedTemporaryFile(mode="w", dir=args.output.parent, delete=False) as stream:
            temporary = Path(stream.name)
            try:
                json.dump(envelope, stream, separators=(",", ":"))
                stream.flush()
                os.fsync(stream.fileno())
                os.replace(temporary, args.output)
            finally:
                temporary.unlink(missing_ok=True)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Snapshot could not be sealed: {error}\n")


if __name__ == "__main__":
    main()
