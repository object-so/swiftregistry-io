// @vitest-environment node
import { spawn, type ChildProcess } from "node:child_process";
import { once } from "node:events";
import { createServer, type AddressInfo } from "node:net";
import { fileURLToPath } from "node:url";
import { afterAll, beforeAll, beforeEach, expect, it } from "vitest";

let child: ChildProcess;
let origin: string;
const cookie = "swr_session=e2e-fake-session";
const orgID = "00000000-0000-0000-0000-0000000000a1";
const request = async (path: string, init?: RequestInit) => {
  const headers = new Headers(init?.headers);
  headers.set("Cookie", cookie); headers.set("Content-Type", "application/json");
  if (init?.method && !["GET", "HEAD", "OPTIONS"].includes(init.method)) {
    const response = await fetch(origin + "/api/auth/csrf", { headers: { Cookie: cookie } });
    if (!response.ok) throw new Error("Owned fixture CSRF handshake failed");
    headers.set("X-CSRF-Token", (await response.json()).token);
  }
  return fetch(origin + path, { ...init, headers });
};

beforeAll(async () => {
  const listener = createServer();
  listener.listen(0, "127.0.0.1"); await once(listener, "listening");
  const port = (listener.address() as AddressInfo).port;
  await new Promise<void>((resolve, reject) => listener.close(error => error ? reject(error) : resolve()));
  origin = `http://127.0.0.1:${port}`;
  child = spawn(process.execPath, [fileURLToPath(new URL("../e2e/mock-api-server.mjs", import.meta.url))], { env: { PATH: process.env.PATH, PORT: String(port), NODE_ENV: "test" }, stdio: "ignore" });
  const deadline = Date.now() + 3000;
  while (Date.now() < deadline) {
    if (child.exitCode !== null) throw new Error("Owned mock API exited before readiness");
    try { if ((await request("/api/auth/me")).status === 200) return; } catch { /* Wait for the owned listener. */ }
    await new Promise(resolve => setTimeout(resolve, 10));
  }
  throw new Error("Owned mock API did not become ready");
});
afterAll(async () => {
  if (child && child.exitCode === null && child.signalCode === null) {
    const exited = once(child, "exit"); child.kill("SIGTERM");
    const timer = setTimeout(() => child.kill("SIGKILL"), 1000);
    try { await exited; } finally { clearTimeout(timer); }
  }
});
beforeEach(async () => { expect((await request("/api/auth/login", { method: "POST", body: JSON.stringify({ email: "dev@example.com", password: "fixture-only" }) })).status).toBe(200); });

it("P2-D-MOCK returns a consistent empty membership and organization list", async () => {
  const me = await (await request("/api/auth/me")).json();
  const orgs = await (await request("/api/orgs")).json();
  expect(orgs).toEqual([]);
  expect(me.memberships).toEqual([]);
  expect((await request(`/api/orgs/${orgID}/scopes`)).status).toBe(404);
});
it("P2-D-MOCK persists a created organization in both discovery responses", async () => {
  const response = await request("/api/orgs", { method: "POST", body: JSON.stringify({ name: "Fixture organization", slug: "fixture-ctx", claimScope: true }) });
  expect(response.status).toBe(201);
  const created = await response.json();
  const orgs = await (await request("/api/orgs")).json();
  const me = await (await request("/api/auth/me")).json();
  expect(orgs).toEqual([expect.objectContaining({ id: created.id, name: created.name, slug: created.slug, role: "owner" })]);
  expect(me.memberships).toEqual([{ organizationID: created.id, name: created.name, slug: created.slug, role: "owner" }]);
  expect(await (await request(`/api/orgs/${created.id}/scopes`)).json()).toEqual([expect.objectContaining({ name: created.slug })]);
});
