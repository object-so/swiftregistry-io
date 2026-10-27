"""Validate the built web image in a disposable, network-isolated Compose fixture."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]


def fixture(image, prefix, values, health, app_host, upstream_host):
    if (not isinstance(health, dict) or not isinstance(health.get("test"), list)
            or health["test"][:3] != ["CMD", "node", "-e"]):
        raise ValueError("Expected source exec-form healthcheck")
    return {"services": {"web": {
        "image": image, "container_name": prefix + "-runtime-web", "pull_policy": "never",
        "read_only": True, "network_mode": "none", "cap_drop": ["ALL"],
        "security_opt": ["no-new-privileges:true"], "cpus": 1, "mem_limit": "768m",
        "tmpfs": ["/tmp:rw,nosuid,nodev,size=64m"],
        "environment": {"APP_HOST": app_host}, "extra_hosts": [upstream_host + ":127.0.0.1"],
        "labels": {"swiftregistry." + key: value for key, value in zip(["repository_id", "run_id", "attempt"], values)},
        "healthcheck": health,
    }}}


def host(value):
    parsed = urlsplit(value)
    if parsed.scheme not in ["http", "https"] or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise ValueError("Invalid public build URL")
    return parsed.hostname


HTTP_CHECK = r'''
const http=require('node:http'); const cases=JSON.parse(process.env.RUNTIME_CASES);
function request(c){return new Promise((resolve,reject)=>{
  const req=http.get({host:'127.0.0.1',port:3000,path:c.path,headers:{Host:c.host,'X-Forwarded-Proto':'https'}},res=>{
    let body='';res.on('data',chunk=>{body+=chunk;if(body.length>2000000)req.destroy(Error('response too large'))});
    res.on('end',()=>{if(res.statusCode!==c.status||(c.text&&!body.includes(c.text))||(c.proxy&&res.headers['x-swiftregistry-fixture']!=='upstream'))reject(Error('runtime response mismatch: '+c.path));else{console.log('runtime-http-ok',c.path,res.statusCode);resolve()}});
  });req.setTimeout(5000,()=>req.destroy(Error('request timeout')));req.on('error',reject);
})}
(async()=>{for(const c of cases)await request(c)})().catch(error=>{console.error(error);process.exit(1)});
'''


def main():
    values = [os.environ[key] for key in ["GITHUB_REPOSITORY_ID", "GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT"]]
    if (os.environ.get("GITHUB_ACTIONS") != "true" or Path(os.environ["GITHUB_WORKSPACE"]).resolve() != ROOT
            or any(not value.isdigit() or int(value) < 1 for value in values)):
        raise ValueError("Expected an owned Actions checkout")
    prefix = "swiftregistry-" + "-".join(values)
    image = "swiftregistry-web:ci-" + "-".join(values)
    app_host = host(os.environ["CI_APP_BASE_URL"])
    public_host = host(os.environ["CI_PUBLIC_BASE_URL"])
    upstream = urlsplit(os.environ["CI_API_INTERNAL_URL"])
    if (upstream.scheme != "http" or upstream.port != 8080 or not upstream.hostname or upstream.username
            or upstream.password or upstream.query or upstream.fragment or app_host == public_host):
        raise ValueError("Expected separated public/app hosts and isolated HTTP upstream")
    inspect = json.loads(subprocess.check_output(["docker", "image", "inspect", image]))[0]
    if (inspect["Os"] != "linux" or inspect["Architecture"] != "amd64" or inspect["Config"]["User"] != "65532:65532"
            or inspect["Config"].get("Volumes")):
        raise ValueError("Unexpected target platform or image default user")
    command = ["docker", "compose", "--env-file", "/dev/null", "-f", str(ROOT / "docker-compose.prod.yml"),
               "config", "--no-interpolate", "--no-env-resolution", "--no-consistency", "--format", "json"]
    source = json.loads(subprocess.check_output(command, timeout=30))
    spec = fixture(image, prefix, values, source["services"]["web"]["healthcheck"], app_host, upstream.hostname)
    name = spec["services"]["web"]["container_name"]
    if subprocess.check_output(["docker", "ps", "-aq", "--filter", "name=^/" + name + "$"], text=True).strip():
        raise RuntimeError("Current runtime fixture already exists")
    with tempfile.TemporaryDirectory(prefix=".ci-runtime-", dir=ROOT) as directory:
        path = Path(directory) / "compose.json"
        path.write_text(json.dumps(spec))
        compose = ["docker", "compose", "--env-file", "/dev/null", "-f", str(path), "-p", prefix]
        model = json.loads(subprocess.check_output([*compose, "config", "--format", "json"], timeout=30))
        if model.get("networks") or model.get("volumes"):
            raise ValueError("Runtime fixture must not create networks or volumes")
        subprocess.run([*compose, "up", "-d", "--wait", "--wait-timeout", "60"], check=True, timeout=90)
        stub = "require('node:http').createServer((q,s)=>{s.writeHead(401,{'content-type':'application/problem+json','x-swiftregistry-fixture':'upstream'});s.end(JSON.stringify({status:401,title:'fixture unauthorized'}))}).listen(8080,'127.0.0.1')"
        subprocess.run(["docker", "exec", "-d", name, "node", "-e", stub], check=True, timeout=10)
        readiness = "const h=require('node:http');const end=Date.now()+5000;function check(){const r=h.get('http://127.0.0.1:8080',s=>process.exit(s.statusCode===401?0:1));r.setTimeout(500,()=>r.destroy());r.on('error',()=>Date.now()<end?setTimeout(check,100):process.exit(1))}check()"
        subprocess.run(["docker", "exec", name, "node", "-e", readiness], check=True, timeout=10)
        cases = [{"path": "/api/healthz", "host": app_host, "status": 200}]
        cases += [{"path": "/" + locale, "host": public_host, "status": 200, "text": 'lang="' + locale + '"'} for locale in ["ko", "en", "ja"]]
        cases += [{"path": "/api/auth/me", "host": app_host, "status": 401, "proxy": True},
                  {"path": "/api/auth/me", "host": public_host, "status": 404}]
        subprocess.run(["docker", "exec", "-e", "RUNTIME_CASES=" + json.dumps(cases), name, "node", "-e", HTTP_CHECK], check=True, timeout=40)
        actual = json.loads(subprocess.check_output(["docker", "inspect", name]))[0]
        if actual["State"]["Health"]["Status"] != "healthy" or not actual["HostConfig"]["ReadonlyRootfs"]:
            raise RuntimeError("Runtime health/read-only proof missing")
        print("runtime-fixture-ok amd64 nonroot readonly healthy HTTP6")
        # The next always() job step reclaims this run-owned container even on failure/cancel.


if __name__ == "__main__":
    main()
