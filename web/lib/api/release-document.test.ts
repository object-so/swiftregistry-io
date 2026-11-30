import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { checkReleaseDocument, getPublicPackages } from "./release-document";

const metadata = { id: "acme.widgets", version: "1.2.0", metadata: {}, resources: [] };
const json = (body: unknown) => Response.json(body, { headers: { "Content-Version": "1" } });
const types: Record<number, string> = { 400: "registry-invalid-request", 404: "registry-resource-not-found", 410: "registry-release-gone" };
const problem = (status: number, type = types[status] ? `tag:swiftregistry.io,2026-10-16:${types[status]}` : "about:blank") =>
  Response.json({ status, type, title: "合成の説明" }, { status, headers: { "Content-Version": "1", "Content-Type": "application/problem+json", "Retry-After": "60" } });
beforeEach(() => vi.stubEnv("API_INTERNAL_URL", "http://api:8080"));
afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); });

it.each(["", "some & plus+ text"])("binds anonymous catalogue or search requests to %j", async query => {
  const fetcher = vi.fn(async () => json({ total: 1, offset: 0, limit: 6, results: [{ identity: "fixture.mypackage" }] }));
  vi.stubGlobal("fetch", fetcher);
  expect(await getPublicPackages(query, 6, 0, "ko", "203.0.113.2")).toMatchObject({
    kind: "found", total: 1, packages: [{ scope: "fixture", name: "mypackage" }],
  });
  const [url, init] = fetcher.mock.calls[0] as unknown as [URL, RequestInit];
  expect(url.pathname).toBe(query ? "/search" : "/search/catalog");
  expect(url.searchParams.get("q")).toBe(query || null);
  expect(init).toMatchObject({ credentials: "omit", cache: "no-store", redirect: "error" });
  expect([...new Headers(init.headers).keys()].sort()).toEqual(["accept", "accept-language", "x-forwarded-for"]);
});
it.each([[400, "invalid"], [401, "denied"], [403, "denied"], [404, "notFound"], [429, "rateLimited"], [503, "unavailable"]] as const)(
  "keeps HTTP %s separate from an empty successful search", async (status, kind) => {
    vi.stubGlobal("fetch", vi.fn(async () => problem(status)));
    expect(await getPublicPackages("fixture", 6, 0, "en", "203.0.113.2")).toEqual({ kind });
  },
);
it("rejects a response with unexpected pagination or an unsafe identity", async () => {
  for (const body of [
    { results: [], total: 0, limit: 6, offset: 7 },
    { results: [{ identity: "bad/path.name" }], total: 1, limit: 6, offset: 0 },
  ]) {
    vi.stubGlobal("fetch", vi.fn(async () => json(body)));
    expect(await getPublicPackages("fixture", 6, 0, "en", "203.0.113.2")).toEqual({ kind: "unavailable" });
  }
});

it.each(["ko", "en", "ja"])("checks registered metadata once using raw coordinates and locale %s", async locale => {
  const fetcher = vi.fn(async () => json(metadata)); vi.stubGlobal("fetch", fetcher);
  expect(await checkReleaseDocument("ACME", "Widgets", "1.2.0+ios", locale, "2001:db8::1")).toEqual({ kind: "present", metadata });
  expect(fetcher).toHaveBeenCalledTimes(1);
  const [url, init] = fetcher.mock.calls[0] as unknown as [URL, RequestInit];
  expect(String(url)).toBe("http://api:8080/ACME/Widgets/1.2.0%2Bios");
  expect(init).toMatchObject({ method: "GET", credentials: "omit", redirect: "error", cache: "no-store" });
  expect(Object.fromEntries(new Headers(init.headers))).toEqual({ accept: "application/vnd.swift.registry.v1+json", "accept-language": locale, "x-forwarded-for": "2001:db8::1" });
});
it.each([[400, "notFound"], [404, "notFound"], [410, "gone"]] as const)("uses recognized domain %s before the document commits", async (status, kind) => {
  vi.stubGlobal("fetch", vi.fn(async () => problem(status)));
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind });
});
it.each([400, 404, 410, 422, 503])("keeps generic HTTP %s unavailable", async status => {
  vi.stubGlobal("fetch", vi.fn(async () => problem(status, "about:blank")));
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
});
it("requires matching error status, protocol version and media type", async () => {
  for (const part of ["status", "version", "media"]) {
    const response = part === "status" ? Response.json({ status: 503, type: `tag:swiftregistry.io,2026-10-16:${types[404]}` }, { status: 404, headers: problem(404).headers }) : problem(404);
    if (part === "version") response.headers.delete("Content-Version");
    if (part === "media") response.headers.set("Content-Type", "text/html");
    vi.stubGlobal("fetch", vi.fn(async () => response));
    expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
  }
});
it.each([null, "", "not-an-ip", "203.0.113.1, 203.0.113.2", " 203.0.113.1", "fe80::1%eth0"])("fails closed for unvalidated IP %s", async ip => {
  const fetcher = vi.fn(); vi.stubGlobal("fetch", fetcher);
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", ip)).toEqual({ kind: "unavailable" }); expect(fetcher).not.toHaveBeenCalled();
});
it.each(["", "http://api/path", "http://api/..", " http://api", "http://api\\", "http://u:p@api", "http://api?", "http://api#", "http://api:0", "ftp://api"])("does not fetch an invalid fixed origin %s", async origin => {
  vi.stubEnv("API_INTERNAL_URL", origin); const fetcher = vi.fn(); vi.stubGlobal("fetch", fetcher);
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "unavailable" }); expect(fetcher).not.toHaveBeenCalled();
});
it.each(["..", "a/b", "a%2fb", "a?x", "a\\b"])("rejects unsafe coordinates %s before fetching", async scope => {
  const fetcher = vi.fn(); vi.stubGlobal("fetch", fetcher);
  expect(await checkReleaseDocument(scope, "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "notFound" }); expect(fetcher).not.toHaveBeenCalled();
});
it.each([null, {}, { ...metadata, id: "other.widgets" }, { ...metadata, version: "9.0.0" }, { ...metadata, resources: null }])("does not declare malformed metadata present: %j", async body => {
  vi.stubGlobal("fetch", vi.fn(async () => json(body)));
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
});
it("preserves versioned throttling without a second request", async () => {
  const fetcher = vi.fn(async () => problem(429)); vi.stubGlobal("fetch", fetcher);
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "rateLimited", retryAfter: 60 }); expect(fetcher).toHaveBeenCalledTimes(1);
});
it("cancels an over-limit body before deciding presence", async () => {
  let cancelled = false;
  vi.stubGlobal("fetch", vi.fn(async () => new Response(new ReadableStream({ start(c) { c.enqueue(new Uint8Array(4 * 1024 * 1024 + 1)); }, cancel() { cancelled = true; } }), { headers: { "Content-Version": "1", "Content-Type": "application/json" } })));
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "unavailable" }); expect(cancelled).toBe(true);
});
it("aborts a stalled probe at the existing ten-second deadline without retry", async () => {
  vi.useFakeTimers(); try {
    const fetcher = vi.fn((_url: URL, init: RequestInit) => new Promise<Response>((_resolve, reject) => init.signal?.addEventListener("abort", () => reject(new Error("aborted")), { once: true }))); vi.stubGlobal("fetch", fetcher);
    const pending = checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1"); await vi.advanceTimersByTimeAsync(10_000);
    expect(await pending).toEqual({ kind: "unavailable" }); expect(fetcher).toHaveBeenCalledTimes(1);
  } finally { vi.useRealTimers(); }
});
