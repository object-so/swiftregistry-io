"""Run pinned Caddy routing checks without host ports, mounts, credentials or production services."""
from pathlib import Path
import copy
import hashlib
import json
import re
import subprocess
import sys
import time
import uuid

root = Path(__file__).resolve().parents[3]
label = sys.argv[1] if len(sys.argv) > 1 else "caddy-incidents-" + uuid.uuid4().hex[:8]
if not re.fullmatch(r"[a-z0-9-]+", label):
    raise SystemExit("Evidence label must contain lowercase ASCII letters, digits and hyphens")
out = root / ".agent" / label
out.mkdir(parents=True, exist_ok=False)
source = (root / "infra/caddy/Caddyfile").read_text()
disabled_profile = (root / "infra/caddy/hosts/disabled.caddy").read_text()
client = (root / "infra/caddy/tests/public-incidents.mjs").read_text()
caddy = re.search(r"(?m)^\s*image:\s*(caddy:\S+)", (root / "docker-compose.prod.yml").read_text()).group(1)
node = re.search(r"(?m)^FROM\s+(node:\S+)", (root / "infra/docker/web.Dockerfile").read_text()).group(1)
if "@sha256:" not in caddy or "@sha256:" not in node:
    raise RuntimeError("Fixture images must be digest pinned")
# Docker client proxy defaults must not inject host proxy credentials into fixtures.
clear = [item for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY", "FTP_PROXY", "http_proxy", "https_proxy", "all_proxy", "no_proxy", "ftp_proxy"] for item in ["--env", key + "="]]
fake = {"ACME_EMAIL": "fixture@example.test", "ACME_CA": "https://acme.invalid.test/directory",
        "PUBLIC_HOST": "public.example.test", "APP_HOST": "app.example.test", "REGISTRY_HOST": "registry.example.test", "ARTIFACT_HOST": "artifact.example.test",
        "REDIRECT_HOSTS": "redirect.example.test", "REDIRECT_HOSTS_HTTP": "http://redirect.example.test",
        "HSTS_MAX_AGE": "604800", "MAX_REQUEST_BODY": "16MB"}
flags = [item for k, v in fake.items() for item in ["--env", k + "=" + v]]
locked = ["--read-only", "--cap-drop", "ALL", "--security-opt", "no-new-privileges"]

def run(args, **kwargs):
    result = subprocess.run(["docker", *args], text=True, capture_output=True, **kwargs)
    if result.returncode:
        (out / "command-error.log").write_text(result.stderr)
        result.check_returncode()
    return result

version = run(["run", "--rm", "--network", "none", *locked, *clear, "--cap-add", "NET_BIND_SERVICE",
               "--entrypoint", "caddy", caddy, "version"]).stdout.strip()

for command in ["adapt", "validate"]:
    r = run(["run", "--rm", "-i", "--network", "none", *locked,
             "--tmpfs", "/tmp:rw,noexec,nosuid,size=16m", *clear, *flags,
             "--env", "DISABLED_HOST_PROFILE=" + disabled_profile,
             "--cap-add", "NET_BIND_SERVICE", "--entrypoint", "/bin/sh", caddy, "-c",
             "mkdir /tmp/hosts; printf '%s' \"$DISABLED_HOST_PROFILE\" > /tmp/hosts/disabled.caddy; "
             "cat > /tmp/Caddyfile; exec caddy " + command + " --config /tmp/Caddyfile --adapter caddyfile"], input=source)
    (out / (command + ".log")).write_text(r.stderr)
    if command == "adapt":
        original = json.loads(r.stdout)
        (out / "adapted.json").write_text(r.stdout)
config = copy.deepcopy(original)
config["admin"] = {"disabled": True}
config["apps"].pop("tls", None)
for i, server in enumerate(config["apps"]["http"]["servers"].values()):
    server["listen"] = [":" + str(8080 + i)]
    server.pop("tls_connection_policies", None)
    server["automatic_https"] = {"disable": True}
for key, server in original["apps"]["http"]["servers"].items():
    if server["routes"] != config["apps"]["http"]["servers"][key]["routes"]:
        raise RuntimeError("HTTP fixture must preserve all routing rules")
(out / "http-fixture.json").write_text(json.dumps(config))
network = "swiftregistry-caddy-" + uuid.uuid4().hex[:10]
containers = []
owned = {"network": network, "containers": containers, "cleanupComplete": False}

def create(args):
    cid = run(["create", *args]).stdout.strip()
    containers.append(cid)
    (out / "owned-resources.json").write_text(json.dumps(owned))
    run(["start", cid])
    return cid

def ready(cid, markers):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        r = run(["logs", cid])
        logs = r.stdout + r.stderr
        if all(marker in logs for marker in markers):
            return
        state = json.loads(run(["inspect", cid]).stdout)[0]["State"]
        if not state["Running"]:
            raise RuntimeError("fixture exited before readiness: " + logs[-1000:])
        time.sleep(0.05)
    raise RuntimeError("fixture readiness deadline")

upstream = '''const http=require('node:http');for(const [port,upstream] of [[8080,'api'],[3000,'web']]){http.createServer((req,res)=>{req.resume();res.setHeader('content-type','application/json');res.end(JSON.stringify({upstream,host:req.headers.host,path:req.url}));}).listen(port,'0.0.0.0',()=>console.log('fixture-ready '+upstream));}'''
run(["network", "create", "--internal", network])
try:
    (out / "owned-resources.json").write_text(json.dumps(owned))
    cid = create(["--network", network, "--network-alias", "api", "--network-alias", "web",
               *locked, *clear, "--user", "1000:1000", "--entrypoint", "node", node, "-e", upstream])
    ready(cid, ["fixture-ready api", "fixture-ready web"])
    cid = create(["--network", network, "--network-alias", "caddy", *locked, *clear, "--cap-add", "NET_BIND_SERVICE", "--user", "65534:65534",
               "--tmpfs", "/tmp:rw,noexec,nosuid,size=16m,mode=1777", "--tmpfs", "/data:rw,noexec,nosuid,size=16m,mode=1777",
               "--tmpfs", "/config:rw,noexec,nosuid,size=16m,mode=1777", "--env", "CADDY_TEST_CONFIG=" + json.dumps(config),
               "--entrypoint", "/bin/sh", caddy, "-c",
               'printf "%s" "$CADDY_TEST_CONFIG" > /tmp/config.json; unset CADDY_TEST_CONFIG; exec caddy run --config /tmp/config.json'])
    ready(cid, ["serving initial configuration"])
    r = subprocess.run(["docker", "run", "--rm", "--network", network, *locked, *clear, "--user", "1000:1000",
                        "--entrypoint", "node", node, "--input-type=module", "--eval", client], text=True, capture_output=True)
    (out / "requests.log").write_text(r.stdout + r.stderr)
    print(r.stdout + r.stderr)
    if r.returncode != 0:
        raise RuntimeError("Caddy routing assertions failed")
finally:
    cleanup_errors = []
    for cid in reversed(containers):
        try:
            r = run(["logs", cid])
            (out / (cid[:12] + ".log")).write_text(r.stdout + r.stderr)
        except Exception as error:
            cleanup_errors.append("logs " + cid + ": " + type(error).__name__)
        for command in [["stop", "--timeout", "5", cid], ["rm", "--force", cid]]:
            try:
                run(command)
            except Exception as error:
                cleanup_errors.append(command[0] + " " + cid + ": " + type(error).__name__)
    try:
        run(["network", "rm", network])
    except Exception as error:
        cleanup_errors.append("network " + network + ": " + type(error).__name__)
    if cleanup_errors:
        raise RuntimeError("Fixture cleanup failed: " + "; ".join(cleanup_errors))
    owned["cleanupComplete"] = True
    (out / "owned-resources.json").write_text(json.dumps(owned))
(out / "evidence.json").write_text(json.dumps({"caddyImage": caddy, "caddyVersion": version, "nodeImage": node,
    "caddyfileSHA": hashlib.sha256(source.encode()).hexdigest(), "routesUnchanged": True,
    "limit": "HTTP-only derived listeners; dummy upstreams, no actual API/Next/TLS/proxy-IP proof"}, indent=2))
