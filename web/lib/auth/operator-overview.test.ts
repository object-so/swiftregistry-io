// @vitest-environment node
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { operatorOverview } from "./operator-overview";

const context = vi.hoisted(() => ({ host: "", origin: "", cookies: vi.fn() }));
vi.mock("next/headers", () => ({
  headers: async () => new Headers({ host: context.host, origin: context.origin, "x-forwarded-host": "admin.fixture.invalid" }),
  cookies: context.cookies,
}));

beforeEach(() => {
  vi.stubEnv("NODE_ENV", "production");
  vi.stubEnv("ADMIN_ORIGIN", "https://admin.fixture.invalid");
  vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://app.fixture.invalid");
  context.host = "admin.fixture.invalid";
  context.origin = "https://admin.fixture.invalid";
  context.cookies.mockReset();
});
afterEach(() => vi.unstubAllEnvs());

it("rejects other hosts and cross-origin requests before accessing cookies", async () => {
  context.host = "app.fixture.invalid";
  expect(await operatorOverview("ko")).toBeNull();
  context.host = "admin.fixture.invalid";
  context.origin = "https://app.fixture.invalid";
  expect(await operatorOverview("ko")).toBeNull();
  expect(context.cookies).not.toHaveBeenCalled();
});

it("sends only the host-only operator session, never follows redirects and projects only identity", async () => {
  const account = { id: "operator", name: "Operator", email: "operator@example.invalid", roles: ["auditor"] };
  const calls: { path?: string; host?: string; cookie?: string }[] = [];
  const server = createServer((req, res) => {
    calls.push({ path: req.url, host: req.headers.host, cookie: req.headers.cookie });
    if (calls.length === 2) { res.writeHead(302, { Location: "/other" }).end(); return; }
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ account: { ...account, extra: "private" }, roleTargets: [{ email: "private" }] }));
  });
  await new Promise<void>(resolve => server.listen(0, "127.0.0.1", resolve));
  try {
    vi.stubEnv("API_INTERNAL_URL", "http://127.0.0.1:" + (server.address() as AddressInfo).port);
    const getAll = vi.fn((key: string) => [{ value: key === "__Host-swr_operator_session" ? "operator-fixture" : "customer-fixture" }]);
    context.cookies.mockResolvedValue({ getAll });
    expect(await operatorOverview("ja")).toEqual(account);
    expect(await operatorOverview("en")).toBeNull();
    expect(calls).toHaveLength(2);
    for (const call of calls) expect(call).toEqual({
      path: "/api/operator/auth/me", host: context.host, cookie: "__Host-swr_operator_session=operator-fixture",
    });
  } finally {
    server.closeAllConnections();
    await new Promise<void>(resolve => server.close(() => resolve()));
  }
});
