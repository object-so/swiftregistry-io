import assert from "node:assert/strict";
import { request } from "node:http";

// Runs only inside the isolated fixture network created by run-public-incidents.py.
function read(host, path, method = "GET") {
  return new Promise((resolve, reject) => {
    const req = request({ hostname: "caddy", port: 8080, path, method, headers: { host } }, (res) => {
      let body = "";
      res.setEncoding("utf8");
      res.on("data", (chunk) => {
        body += chunk;
        if (body.length > 65536) req.destroy(new Error("fixture response too large"));
      });
      res.on("end", () => resolve({ status: res.statusCode, body }));
      res.on("error", reject);
    });
    req.setTimeout(10000, () => req.destroy(new Error("fixture request deadline")));
    req.on("error", reject);
    req.end();
  });
}

let checked = 0;
const blocked = [
  "/api/status/incidents", "/api/status/incidents/", "/api/status/incidents/fixture-1",
  "/api/status/incidents/fixture-1/child", "/api/status/%69ncidents/fixture-1",
  "/api/status/incidents%2Ffixture-1", "/api/status/incidents/../incidents/fixture-1",
  "/api/status//incidents/fixture-1",
];
for (const method of ["GET", "HEAD", "POST", "OPTIONS"]) {
  for (const path of blocked) {
    const res = await read("registry.example.test", path, method);
    assert.equal(res.status, 404, `${method} registry ${path}`);
    checked++;
  }
}
for (const host of ["public.example.test", "app.example.test"]) {
  for (const path of ["/api/status/incidents", "/api/status/incidents/fixture-1"]) {
    const res = await read(host, path);
    assert.equal(res.status, 200);
    const upstream = host === "app.example.test" ? "api" : "web";
    assert.deepEqual(JSON.parse(res.body), { upstream, host, path });
    checked++;
  }
}
for (const path of ["/demo/status", "/demo/status/1.0.0", "/demo/status/1.0.0/Package.swift"]) {
  const res = await read("registry.example.test", path);
  assert.equal(res.status, 200);
  assert.deepEqual(JSON.parse(res.body), { upstream: "api", host: "registry.example.test", path });
  checked++;
}
console.log(`PASS ${checked} Caddy host/path/method checks; synthetic upstreams, not full API or TLS proof`);
