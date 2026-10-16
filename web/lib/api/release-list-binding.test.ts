import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { getPublicReleaseList } from "./public-release";
import { checkPackageDocument } from "./release-document";
beforeEach(() => { vi.stubEnv("API_INTERNAL_URL", "http://api:8080");vi.stubEnv("NEXT_PUBLIC_REGISTRY_BASE_URL", "https://registry.example.test"); });
afterEach(() => { vi.unstubAllGlobals();vi.unstubAllEnvs(); });
const response = (id: string) => Response.json({ metadata: { id }, releases: {} }, { headers: { "Content-Version": "1" } });
for (const id of ["acme.other", "other.widgets"]) {
  it(`rejects another package ${id} in browser lists`, async () => {
    vi.stubGlobal("fetch", vi.fn(async () => response(id)));
    expect(await getPublicReleaseList("acme", "widgets", "en")).toEqual({ kind: "unavailable" });
  });
  it(`rejects another package ${id} before declaring a document present`, async () => {
    vi.stubGlobal("fetch", vi.fn(async () => response(id)));
    expect(await checkPackageDocument("acme", "widgets", "en", "203.0.113.1")).toEqual({ kind: "unavailable" });
  });
}
it.each(["Widgets", "widgets.json", "Widgets.json"])("retains Core case and registered JSON representation alias %s", async name => {
  vi.stubGlobal("fetch", vi.fn(async () => response("acme.widgets")));
  expect(await getPublicReleaseList("ACME", name, "en")).toEqual({ kind: "found", id: "acme.widgets", releases: [] });
  expect(await checkPackageDocument("ACME", name, "en", "203.0.113.1")).toEqual({ kind: "present", list: { kind: "found", id: "acme.widgets", releases: [] } });
});
it("does not invent a case-insensitive representation suffix", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => response("acme.widgets")));
  expect(await getPublicReleaseList("acme", "widgets.JSON", "en")).toEqual({ kind: "unavailable" });
});
