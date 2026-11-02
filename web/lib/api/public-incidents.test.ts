import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { getPublicIncident, getPublicIncidents } from "./public-incidents";

const text = { ko: "합성 기록", en: "Synthetic record", ja: "合成記録" };
const incident = { id: "fixture-1", title: text, severity: "degraded", affected: ["cdn"], startedAt: "2026-10-16T01:00:00Z",
  updates: [{ at: "2026-10-16T01:00:00Z", status: "investigating", text }] };
const json = (body: unknown, status = 200) => Response.json(body, { status, headers: { "Content-Version": "1" } });
const problem = (status: number) => Response.json({ type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found", title: "Not Found", status }, { status,
  headers: { "Content-Version": "1", "Content-Type": "application/problem+json" } });
beforeEach(() => vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://app.example.test"));
afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); });

it("reads a real empty feed without inventing health and omits credentials", async () => {
  const fetcher = vi.fn(async () => json({ incidents: [] })); vi.stubGlobal("fetch", fetcher);
  expect(await getPublicIncidents("en")).toEqual({ kind: "found", value: [] });
  const [url, init] = fetcher.mock.calls[0] as unknown as [URL, RequestInit];
  expect(String(url)).toBe("https://app.example.test/api/status/incidents");
  expect(init).toMatchObject({ method: "GET", credentials: "omit", cache: "no-store", redirect: "error",
    headers: { Accept: "application/json", "Accept-Language": "en" } });
  expect(new Headers(init.headers).has("Authorization")).toBe(false);
});

it("shares selected public fields between list and detail without copying private fields", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: URL) => json(url.pathname.endsWith("fixture-1")
    ? { ...incident, privateRecord: "secret", title: { ...text, privateRecord: "secret" } }
    : { incidents: [{ ...incident, privateRecord: "secret" }] })));
  const list = await getPublicIncidents("ko"), detail = await getPublicIncident("fixture-1", "ko");
  expect(list).toEqual({ kind: "found", value: [incident] }); expect(detail).toEqual({ kind: "found", value: incident });
});

it("preserves plain text and optional fields", async () => {
  const record = { ...incident, rootCause: { ...text, en: "<script>plain text</script>" }, prevention: text, resolvedAt: "2026-10-16T02:00:00Z", updates: [...incident.updates, { at: "2026-10-16T02:00:00Z", status: "resolved", text }] };
  vi.stubGlobal("fetch", vi.fn(async () => json(record)));
  expect(await getPublicIncident("fixture-1", "en")).toEqual({ kind: "found", value: record });
});

it("rejects unsafe route segments before fetching and defers safe domain rejection to the API", async () => {
  const fetcher = vi.fn(async () => problem(404)); vi.stubGlobal("fetch", fetcher);
  for (const id of ["", ".", "..", "a/b", "a\\b", "a%2fb", "a?x", "a#x", "a\u0000b", "x".repeat(65)]) {
    expect(await getPublicIncident(id, "en")).toEqual({ kind: "notFound" });
  }
  expect(fetcher).not.toHaveBeenCalled();
  expect(await getPublicIncident("Uppercase", "en")).toEqual({ kind: "notFound" });
  expect(fetcher).toHaveBeenCalledTimes(1);
});

it("never fetches on the server or with an unsafe/missing configured origin", async () => {
  const fetcher = vi.fn(); vi.stubGlobal("fetch", fetcher);
  for (const origin of ["", "https://user:pass@app.example.test", "https://app.example.test/path", "https://app.example.test?x=1", "https://app.example.test#x", "ftp://app.example.test"]) {
    vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", origin); expect(await getPublicIncidents("en")).toEqual({ kind: "unavailable" });
  }
  vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://app.example.test");vi.stubGlobal("window", undefined);
  expect(await getPublicIncidents("en")).toEqual({ kind: "unavailable" }); expect(fetcher).not.toHaveBeenCalled();
});

it("keeps missing, unavailable, rate-limited and aborted results distinct", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => problem(404)));
  expect(await getPublicIncidents("en")).toEqual({ kind: "unavailable" });
  expect(await getPublicIncident("unknown", "en")).toEqual({ kind: "notFound" });
  vi.stubGlobal("fetch", vi.fn(async () => new Response(null, { status: 429, headers: { "Retry-After": "60" } })));
  expect(await getPublicIncidents("en")).toEqual({ kind: "rateLimited", retryAfter: 60 });
  const abort = new AbortController(); abort.abort();
  expect(await getPublicIncidents("en", abort.signal)).toEqual({ kind: "aborted" });
  vi.stubGlobal("fetch", vi.fn(async () => json({}, 503)));
  expect(await getPublicIncidents("en")).toEqual({ kind: "unavailable" });
});

it("rejects invalid response shapes instead of showing an empty successful history", async () => {
  for (const body of [{}, { incidents: null }, { incidents: [incident, incident] }, { incidents: Array(257).fill(incident) },
    ...[{ severity: "healthy" }, { affected: ["unknown"] }, { affected: ["cdn", "cdn"] }, { title: { en: "only" } },
      { updates: [] }, { updates: [{ at: incident.startedAt, status: "unknown", text }] }, { startedAt: "not-a-date" },
      { rootCause: null }, { id: "../unsafe" }, { title: { ...text, en: "x".repeat(257) } }].map(patch => ({ incidents: [{ ...incident, ...patch }] }))]) {
    vi.stubGlobal("fetch", vi.fn(async () => json(body)));
    expect(await getPublicIncidents("en")).toEqual({ kind: "unavailable" });
  }
});

it("rejects redirects, wrong protocol headers, malformed JSON and oversized streams", async () => {
  let cancelled = false;
  const responses = [new Response(null, { status: 302, headers: { Location: "https://other.example.test" } }),
    Response.json({ incidents: [] }), new Response("<html>", { headers: { "Content-Version": "1", "Content-Type": "text/html" } }),
    new Response("{", { headers: { "Content-Version": "1", "Content-Type": "application/json" } }),
    new Response(new ReadableStream({ start(c) { c.enqueue(new Uint8Array(4 * 1024 * 1024 + 1)); }, cancel() { cancelled = true; } }),
      { headers: { "Content-Version": "1", "Content-Type": "application/json" } })];
  for (const response of responses) { vi.stubGlobal("fetch", vi.fn(async () => response)); expect(await getPublicIncidents("en")).toEqual({ kind: "unavailable" }); }
  expect(cancelled).toBe(true);
});

it("propagates navigation cancellation without retrying or showing an outage", async () => {
  const signal = new AbortController(); let observed: AbortSignal | undefined;
  const fetcher = vi.fn((_url: URL, init: RequestInit) => new Promise<Response>((_resolve, reject) => {
    observed = init.signal as AbortSignal;
    observed.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")), { once: true });
  }));
  vi.stubGlobal("fetch", fetcher);
  const pending = getPublicIncidents("en", signal.signal); signal.abort();
  expect(await pending).toEqual({ kind: "aborted" }); expect(observed?.aborted).toBe(true); expect(fetcher).toHaveBeenCalledTimes(1);
});

it("ends a stalled read at its deadline without automatic retries", async () => {
  vi.useFakeTimers();
  try {
    const fetcher = vi.fn((_url: URL, init: RequestInit) => new Promise<Response>((_resolve, reject) => {
      init.signal?.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")), { once: true });
    }));
    vi.stubGlobal("fetch", fetcher);
    const pending = getPublicIncidents("en"); await vi.advanceTimersByTimeAsync(10_000);
    expect(await pending).toEqual({ kind: "unavailable" }); expect(fetcher).toHaveBeenCalledTimes(1);
  } finally { vi.useRealTimers(); }
});

it("requires HTTPS in production and refuses a mismatched successful detail", async () => {
  const fetcher = vi.fn(async () => json(incident)); vi.stubGlobal("fetch", fetcher);
  vi.stubEnv("NODE_ENV", "production"); vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "http://app.example.test");
  expect(await getPublicIncidents("en")).toEqual({ kind: "unavailable" }); expect(fetcher).not.toHaveBeenCalled();
  vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://app.example.test");
  expect(await getPublicIncident("other-id", "en")).toEqual({ kind: "unavailable" });
});

it.each(["2026-02-31T00:00:00Z", "2026-01-01T24:00:00Z", "2025-02-29T01:00:00Z"])("rejects calendar/time normalization in %s", async startedAt => {
  vi.stubGlobal("fetch", vi.fn(async () => json({ ...incident, startedAt })));
  expect(await getPublicIncident("fixture-1", "en")).toEqual({ kind: "unavailable" });
});
it("does not treat a proxy or unversioned 404 as an incident-level absence", async () => {
  for (const response of [new Response("<html>missing</html>", { status: 404, headers: { "Content-Type": "text/html" } }),
    new Response(null, { status: 404, headers: { "Content-Type": "application/problem+json" } })]) {
    vi.stubGlobal("fetch", vi.fn(async () => response));
    expect(await getPublicIncident("unknown", "en")).toEqual({ kind: "unavailable" });
  }
});

it.each([
  { title: "Not Found", status: 404 },
  { type: "about:blank", title: "Not Found", status: 404 },
  { type: "urn:example:unknown", title: "Not Found", status: 404 },
  { type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found", status: 503 },
  { type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found", status: "404" },
  null,
])("requires a recognized domain identity and matching problem status: %j", async body => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(body, { status: 404,
    headers: { "Content-Version": "1", "Content-Type": "application/problem+json" } })));
  expect(await getPublicIncident("unknown", "en")).toEqual({ kind: "unavailable" });
});

it("recognizes typed absence without parsing localized prose", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({
    type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found", status: 404, title: "存在しません", detail: "합성 설명",
  }, { status: 404, headers: { "Content-Version": "1", "Content-Type": "application/problem+json; charset=utf-8" } })));
  expect(await getPublicIncident("unknown", "ja")).toEqual({ kind: "notFound" });
});

it("rejects malformed and oversized problem bodies", async () => {
  let cancelled = false;
  for (const body of ["{", new ReadableStream<Uint8Array>({
    start(controller) { controller.enqueue(new Uint8Array(4 * 1024 * 1024 + 1)); },
    cancel() { cancelled = true; },
  })]) {
    vi.stubGlobal("fetch", vi.fn(async () => new Response(body, { status: 404,
      headers: { "Content-Version": "1", "Content-Type": "application/problem+json" } })));
    expect(await getPublicIncident("unknown", "en")).toEqual({ kind: "unavailable" });
  }
  expect(cancelled).toBe(true);
});

it("accepts valid leap days, offset instants and low years without normalizing their calendar dates", async () => {
  for (const startedAt of ["2024-02-29T23:59:59.123456789+09:00", "0026-01-01T00:00:00Z"]) {
    const value = { ...incident, startedAt };
    vi.stubGlobal("fetch", vi.fn(async () => json(value)));
    expect(await getPublicIncident("fixture-1", "en")).toEqual({ kind: "found", value });
  }
});
