import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { checkIncidentDocument } from "./incident-document";
const text = { ko: "합성", en: "Fixture", ja: "合成" };
const incident = { id: "fixture-1", title: text, severity: "degraded", affected: ["cdn"], startedAt: "2026-10-16T01:00:00Z", updates: [{ at: "2026-10-16T01:00:00Z", status: "identified", text }] };
const feed = (incidents: unknown[] = [incident]) => Response.json({ incidents }, { headers: { "Content-Version": "1" } });
beforeEach(() => vi.stubEnv("API_INTERNAL_URL", "http://api:8080"));
afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); });
it("uses the complete validated feed for presence and absence, including an empty feed", async () => {
  vi.stubGlobal("fetch", vi.fn().mockResolvedValueOnce(feed()).mockResolvedValueOnce(feed()).mockResolvedValueOnce(feed([])));
  expect(await checkIncidentDocument("fixture-1", "en", "203.0.113.1")).toEqual({ kind: "present", incident });
  expect(await checkIncidentDocument("missing", "en", "203.0.113.1")).toEqual({ kind: "notFound" });
  expect(await checkIncidentDocument("missing", "en", "203.0.113.1")).toEqual({ kind: "notFound" });
});
it("forwards only the validated client IP and locale without credentials or redirects", async () => {
  const fetcher = vi.fn(async () => feed()); vi.stubGlobal("fetch", fetcher);
  await checkIncidentDocument("fixture-1", "ja", "2001:db8::1");
  expect(fetcher).toHaveBeenCalledTimes(1);
  const [url, init] = fetcher.mock.calls[0] as unknown as [URL, RequestInit];
  expect(String(url)).toBe("http://api:8080/api/status/incidents");
  expect(init).toMatchObject({ method: "GET", credentials: "omit", redirect: "error", cache: "no-store" });
  expect(Object.fromEntries(new Headers(init.headers))).toEqual({ accept: "application/json", "accept-language": "ja", "x-forwarded-for": "2001:db8::1" });
});
it.each([null, "", "203.0.113.1, 203.0.113.2", "not-an-ip", " 203.0.113.1", "fe80::1%eth0"])("fails closed for missing or ambiguous source %s", async ip => {
  const fetcher = vi.fn(); vi.stubGlobal("fetch", fetcher);
  expect(await checkIncidentDocument("missing", "en", ip)).toEqual({ kind: "unavailable" }); expect(fetcher).not.toHaveBeenCalled();
});
it.each(["", "ftp://api", "http://u:p@api", "http://api/api", "http://api?x=1", "http://api#x", "http://api:0", "http://api\\evil"])("rejects an invalid configured origin %s", async origin => {
  vi.stubEnv("API_INTERNAL_URL", origin); const fetcher = vi.fn(); vi.stubGlobal("fetch", fetcher);
  expect(await checkIncidentDocument("missing", "en", "203.0.113.1")).toEqual({ kind: "unavailable" }); expect(fetcher).not.toHaveBeenCalled();
});
it.each([404, 503])("does not turn an upstream %s into an absent incident", async status => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ status }, { status, headers: { "Content-Version": "1", "Content-Type": "application/problem+json" } })));
  expect(await checkIncidentDocument("missing", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
});
it("preserves upstream throttling without a second request", async () => {
  const fetcher = vi.fn(async () => new Response(null, { status: 429, headers: { "Retry-After": "60" } }));vi.stubGlobal("fetch", fetcher);
  expect(await checkIncidentDocument("missing", "en", "203.0.113.1")).toEqual({ kind: "rateLimited", retryAfter: 60 });expect(fetcher).toHaveBeenCalledTimes(1);
});
it.each([{ incidents: [{ ...incident, title: { en: "incomplete" } }] }, { incidents: [incident, incident] }, { incidents: [{ ...incident, startedAt: "2026-02-31T00:00:00Z" }] }])("rejects a malformed feed rather than declaring absence", async ({ incidents }) => {
  vi.stubGlobal("fetch", vi.fn(async () => feed(incidents)));
  expect(await checkIncidentDocument("missing", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
});
it("requires versioned JSON and bounds the response before a missing decision", async () => {
  for (const response of [Response.json({ incidents: [] }), new Response(" ".repeat(4 * 1024 * 1024 + 1), { headers: { "Content-Version": "1", "Content-Type": "application/json" } })]) {
    vi.stubGlobal("fetch", vi.fn(async () => response));expect(await checkIncidentDocument("missing", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
  }
});
it("cancels a stalled gate at the existing read deadline without retry", async () => {
  vi.useFakeTimers();try {
    const fetcher = vi.fn((_url: URL, init: RequestInit) => new Promise<Response>((_resolve, reject) => init.signal?.addEventListener("abort", () => reject(new Error("aborted")))));vi.stubGlobal("fetch", fetcher);
    const pending = checkIncidentDocument("missing", "en", "203.0.113.1");await vi.advanceTimersByTimeAsync(10_000);
    expect(await pending).toEqual({ kind: "unavailable" });expect(fetcher).toHaveBeenCalledTimes(1);
  } finally { vi.useRealTimers(); }
});
