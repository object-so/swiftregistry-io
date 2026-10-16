import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { getPublicRelease } from "./public-release";
import { checkReleaseDocument, checkPackageDocument } from "./release-document";
const metadata = { id: "acme.widgets", version: "1.2.0", metadata: {}, resources: [] };
beforeEach(() => { vi.stubEnv("API_INTERNAL_URL", "http://api:8080");vi.stubEnv("NEXT_PUBLIC_REGISTRY_BASE_URL", "https://registry.example.test"); });
afterEach(() => { vi.unstubAllGlobals();vi.unstubAllEnvs(); });
it("transfers only the already validated initial release metadata", async () => {
  const fetcher = vi.fn(async () => Response.json(metadata, { headers: { "Content-Version": "1" } }));vi.stubGlobal("fetch", fetcher);
  expect(await checkReleaseDocument("acme", "widgets", "1.2.0", "en", "203.0.113.1")).toEqual({ kind: "present", metadata });
  expect(fetcher).toHaveBeenCalledTimes(1);
});
it("transfers parsed canonical empty list data without another operation", async () => {
  const fetcher = vi.fn(async () => Response.json({ metadata: { id: "acme.empty" }, releases: {} }, { headers: { "Content-Version": "1" } }));vi.stubGlobal("fetch", fetcher);
  expect(await checkPackageDocument("acme", "empty", "en", "203.0.113.1")).toEqual({ kind: "present", list: { kind: "found", id: "acme.empty", releases: [] } });
  expect(fetcher).toHaveBeenCalledTimes(1);
});
it("reuses matching metadata and fetches only the canonical manifest", async () => {
  const fetcher = vi.fn(async () => new Response("// synthetic manifest", { headers: { "Content-Version": "1", "Content-Type": "text/x-swift" } }));vi.stubGlobal("fetch", fetcher);
  expect(await getPublicRelease("ACME", "Widgets", "1.2.0+ios", "en", undefined, metadata)).toMatchObject({ kind: "found", release: { id: "acme.widgets", version: "1.2.0", manifest: "// synthetic manifest" } });
  expect(fetcher).toHaveBeenCalledTimes(1);expect((fetcher.mock.calls[0] as unknown as [Request])[0].url).toBe("https://registry.example.test/acme/widgets/1.2.0/Package.swift");
});
it.each([null, {}, { ...metadata, id: "other.widgets" }, { ...metadata, version: "2.0.0" }])("does not fetch when supplied metadata fails binding: %j", async snapshot => {
  const fetcher=vi.fn();vi.stubGlobal("fetch",fetcher);
  expect(await getPublicRelease("acme", "widgets", "1.2.0", "en", undefined, snapshot)).toEqual({kind:"unavailable"});expect(fetcher).not.toHaveBeenCalled();
});
