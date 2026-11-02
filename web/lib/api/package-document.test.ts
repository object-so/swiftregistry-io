import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { checkPackageDocument } from "./release-document";
const list = { metadata: { id: "acme.widgets" }, releases: { "1.2.0": {}, "1.1.0": { problem: { status: 410 } } } };
const json = (body: unknown) => Response.json(body, { headers: { "Content-Version": "1" } });
const problem = (status: number, suffix = "registry-resource-not-found") => Response.json({ status, type: `tag:swiftregistry.io,2026-10-16:${suffix}` }, { status, headers: { "Content-Version": "1", "Content-Type": "application/problem+json", "Retry-After": "60" } });
beforeEach(() => vi.stubEnv("API_INTERNAL_URL", "http://api:8080"));
afterEach(() => { vi.unstubAllGlobals();vi.unstubAllEnvs(); });
it.each([list, { ...list, releases: {} }])("checks canonical registered lists including empty: %j", async body => {
  const fetcher = vi.fn(async () => json(body));vi.stubGlobal("fetch", fetcher);
  expect(await checkPackageDocument("ACME", "Widgets", "ja", "2001:db8::1")).toEqual({ kind: "present", list: { kind: "found", id: "acme.widgets", releases: Object.entries(body.releases).map(([version, value]) => ({ version, withdrawn: "problem" in value })) } });
  expect(fetcher).toHaveBeenCalledTimes(1);
  const [url, init] = fetcher.mock.calls[0] as unknown as [URL, RequestInit];
  expect(String(url)).toBe("http://api:8080/ACME/Widgets");
  expect(init).toMatchObject({ method: "GET", credentials: "omit", redirect: "error", cache: "no-store" });
  expect(Object.fromEntries(new Headers(init.headers))).toEqual({ accept: "application/vnd.swift.registry.v1+json", "accept-language": "ja", "x-forwarded-for": "2001:db8::1" });
});
it.each([[400, "registry-invalid-request", "notFound"], [404, "registry-resource-not-found", "notFound"], [410, "registry-release-gone", "unavailable"], [404, "about:blank", "unavailable"], [503, "other", "unavailable"], [429, "rate", "rateLimited"]])("preserves recognized list error%s", async (status, suffix, kind) => {
  const fetcher = vi.fn(async () => problem(Number(status), String(suffix)));vi.stubGlobal("fetch", fetcher);
  expect((await checkPackageDocument("acme", "widgets", "en", "203.0.113.1")).kind).toBe(kind);expect(fetcher).toHaveBeenCalledTimes(1);
});
it.each([null, {}, { releases: {} }, { ...list, metadata: { id: "unsafe/name" } }, { ...list, releases: [] }, { ...list, releases: { "1.2.0": { problem: { status: 500 } } } }])("does not declare malformed list present: %j", async body => {
  vi.stubGlobal("fetch", vi.fn(async () => json(body)));
  expect(await checkPackageDocument("acme", "widgets", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
});
it("does not fetch an ambiguous peer identity", async () => {
  const fetcher=vi.fn();vi.stubGlobal("fetch",fetcher);
  expect(await checkPackageDocument("acme", "widgets", "en", "203.0.113.1, 203.0.113.2")).toEqual({kind:"unavailable"});expect(fetcher).not.toHaveBeenCalled();
});
