"""Disposable Linux fixture; real server/SwiftPM, no Docker socket or host credentials."""
import http.server
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import threading
import time
import urllib.parse
import urllib.request


def require(value):
    if not value:
        raise RuntimeError("Fixture assertion failed")


def main():
    require(os.environ.get("RUN_ONBOARDING_LIVE_TESTS") == "1")
    run_id = os.environ.get("ONBOARDING_LIVE_RUN_ID", "")
    require(re.fullmatch(r"[a-f0-9]{16}", run_id))
    database = urllib.parse.urlsplit(os.environ["DATABASE_URL"])
    require(database.path == "/swiftregistry_test_onboarding_live_" + run_id)
    require(database.hostname in {"localhost", "127.0.0.1"}
            or database.hostname.startswith("swiftregistry-gc-claims-pg"))
    storage = urllib.parse.urlsplit(os.environ["S3_ENDPOINT"])
    require(os.environ.get("RUN_S3_INTEGRATION_TESTS") == "1" and os.environ.get("S3_BUCKET_ARTIFACTS"))
    require(storage.scheme == "http" and not storage.username and not storage.password
            and not storage.query and not storage.fragment
            and (storage.hostname in {"minio", "localhost", "127.0.0.1"}
                 or storage.hostname.startswith("swiftregistry-audit-minio-")))
    registry = "https://swiftregistry-onboarding-proxy:8443"
    require(os.environ.get("REGISTRY_BASE_URL") == registry)
    require(os.environ.get("HTTP_HOST") == "0.0.0.0" and os.environ.get("HTTP_PORT") == "8081")
    executable = "/work/.build/debug/swiftregistry"
    require(Path(executable).is_file())
    scope = "onb-" + run_id
    ready, result, complete = threading.Event(), threading.Event(), threading.Event()
    lock = threading.Lock()
    state = {"payload": None, "passed": False}

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def reply(self, status, body=None):
            data = json.dumps(body).encode() if body is not None else b""
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path != "/fixture":
                return self.reply(404)
            self.reply(200, {"fixture": "onboarding-publish", "runID": run_id})

        def do_POST(self):
            if self.headers.get("X-Onboarding-Fixture") != run_id:
                return self.reply(403)
            if self.path == "/complete":
                complete.set()
                ready.set()
                return self.reply(204)
            if self.path != "/publish":
                return self.reply(404)
            try:
                size = int(self.headers.get("Content-Length", "0"))
                require(0 < size <= 512 and self.headers.get("Content-Type") == "application/json")
                self.connection.settimeout(10)
                payload = json.loads(self.rfile.read(size))
                require(set(payload) == {"token", "scope"} and payload["scope"] == scope)
                require(isinstance(payload["token"], str) and re.fullmatch(r"swr_[A-Za-z0-9_-]{43}", payload["token"]))
                with lock:
                    if state["payload"] is not None:
                        return self.reply(409)
                    state["payload"] = payload
                ready.set()
                result.wait()
                self.reply(201 if state["passed"] else 500, {"passed": state["passed"]})
            except Exception:
                self.reply(400)

    def checked(arguments, cwd=None):
        process = subprocess.run(arguments, cwd=cwd, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        require(process.returncode == 0)

    api = None
    control = None
    try:
        checked([executable, "migrate", "--env", "testing"])
        api = subprocess.Popen([executable, "serve", "--env", "testing"],
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + 30
        while True:
            require(api.poll() is None and time.monotonic() < deadline)
            try:
                with urllib.request.urlopen("http://127.0.0.1:8081/healthz", timeout=1) as response:
                    if response.status == 200:
                        break
            except OSError:
                pass
            time.sleep(0.1)
        class Server(http.server.ThreadingHTTPServer):
            def handle_error(self, *_):
                pass  # Browser and fixture exit statuses report failure without raw tracebacks.
        control = Server(("0.0.0.0", 8082), Handler)
        threading.Thread(target=control.serve_forever, daemon=True).start()
        ready.wait()
        require(state["payload"] is not None)
        with tempfile.TemporaryDirectory(prefix="onboarding-client-") as temporary:
            root = Path(temporary)
            os.chmod(root, 0o700)
            netrc = root / "fixture.netrc"
            netrc.write_text("machine swiftregistry-onboarding-proxy login token password " + state["payload"]["token"] + "\n")
            os.chmod(netrc, 0o600)
            state["payload"] = {"scope": scope}
            config = root / "config"
            config.mkdir()
            (config / "registries.json").write_text(json.dumps({"version": 1,
                "registries": {scope: {"url": registry}},
                "authentication": {"swiftregistry-onboarding-proxy:8443": {"type": "token"}},
                "security": {"packageOverrides": {scope + ".mypackage": {"signing": {"onUnsigned": "warn"}}}}}))

            def swift(command, directory, *arguments):
                checked(["swift", command, "--package-path", str(directory), "--netrc-file", str(netrc),
                         "--config-path", str(config), "--security-path", str(root / "security"),
                         "--cache-path", str(root / "cache"), *arguments], cwd=directory)

            package = root / "package"
            sources = package / "Sources/MyPackage"
            sources.mkdir(parents=True)
            (package / "Package.swift").write_text('// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: "MyPackage", products: [.library(name: "MyPackage", targets: ["MyPackage"])], targets: [.target(name: "MyPackage")])\n')
            (sources / "MyPackage.swift").write_text("public let answer = 42\n")
            swift("package-registry", package, "publish", scope + ".MyPackage", "1.0.0", "--url", registry)
            consumer = root / "consumer"
            consumer_sources = consumer / "Sources/Consumer"
            consumer_sources.mkdir(parents=True)
            (consumer / "Package.swift").write_text('// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: "Consumer", dependencies: [.package(id: "' + scope + '.MyPackage", exact: "1.0.0")], targets: [.executableTarget(name: "Consumer", dependencies: [.product(name: "MyPackage", package: "' + scope + '.mypackage")])])\n')
            (consumer_sources / "main.swift").write_text("import MyPackage\nprecondition(answer == 42)\n")
            swift("package", consumer, "resolve")
            pins = json.loads((consumer / "Package.resolved").read_text())["pins"]
            require(len(pins) == 1 and pins[0]["identity"].lower() == scope + ".mypackage"
                    and pins[0]["kind"] == "registry" and pins[0]["state"]["version"] == "1.0.0")
            swift("run", consumer, "Consumer")
        state["passed"] = True
        result.set()
        complete.wait()
    finally:
        result.set()
        if control:
            control.shutdown()
            control.server_close()
        if api:
            api.terminate()
            try:
                api.wait(timeout=10)
            except subprocess.TimeoutExpired:
                api.kill()
                api.wait()
    require(state["passed"])
    print("PASS real server, browser token, S3 publish, fresh resolve and consumer execution; API stopped")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        print("Onboarding fixture failed; details suppressed")
        raise SystemExit(1)
