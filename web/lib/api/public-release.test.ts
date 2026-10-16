import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getPublicRelease, getPublicReleaseList } from "./public-release";

const checksum = "a".repeat(64);
const metadata = () => ({ id: "acme.widgets", version: "1.2.0", metadata: {},
  resources: [{ name: "source-archive", type: "application/zip", checksum }], publishedAt: "2026-10-16T00:00:00Z" });
const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), {
  status, headers: { "Content-Type": "application/json", "Content-Version": "1" },
});
const problemTypes: Record<number, string> = { 400: "registry-invalid-request", 404: "registry-resource-not-found", 410: "registry-release-gone" };
const problem = (status: number) => new Response(JSON.stringify({ status, title: "Synthetic localized title",
  type: problemTypes[status] ? `tag:swiftregistry.io,2026-10-16:${problemTypes[status]}` : "about:blank",
}), { status, headers: { "Content-Type": "application/problem+json", "Content-Version": "1" } });

describe("public release list reads", () => {
  it("keeps real withdrawn entries without following response URLs or claiming a latest version", async () => {
    fetcher.mockResolvedValueOnce(json({ metadata: { id: "acme.widgets" }, releases: {
      "1.2.0": { url: "https://other.test/not-followed" },
      "1.1.0": { problem: { status: 410, title: "Gone" } },
    } }));
    expect(await getPublicReleaseList("ACME", "Widgets", "ja")).toEqual({ kind: "found", id: "acme.widgets",
      releases: [{ version: "1.2.0", withdrawn: false }, { version: "1.1.0", withdrawn: true }] });
    expect(fetcher).toHaveBeenCalledTimes(1);
    const request = fetcher.mock.calls[0][0] as Request;
    expect(request.url).toBe("https://registry.example.test/ACME/Widgets");
    expect(request.credentials).toBe("omit"); expect(request.redirect).toBe("manual");
    expect(request.headers.has("Cookie")).toBe(false); expect(request.headers.has("Authorization")).toBe(false);
  });
  it("preserves an empty real release list", async () => {
    fetcher.mockResolvedValueOnce(json({ metadata: { id: "acme.widgets" }, releases: {} }));
    expect(await getPublicReleaseList("acme", "widgets", "en")).toEqual({ kind: "found", id: "acme.widgets", releases: [] });
  });
  it.each([null, [], { releases: [] }, { releases: null },
    { releases: { "1.2.0": null } }, { releases: { "1.2.0": [] } }, { releases: { "../1.2.0": {} } },
    { releases: { "1.2.0+alias": {} } }, { releases: { "1.2.0": { problem: { status: 500 } } } },
  ])("rejects malformed lists and noncanonical release entries", async (value) => {
    fetcher.mockResolvedValueOnce(json(value));
    expect(await getPublicReleaseList("acme", "widgets", "en")).toEqual({ kind: "unavailable" });
  });
  it.each([[404, "notFound"], [503, "unavailable"]] as const)("preserves list HTTP %s", async (status, kind) => {
    fetcher.mockResolvedValueOnce(problem(status));
    expect(await getPublicReleaseList("acme", "widgets", "en")).toEqual({ kind });
  });
  it("rejects invalid list identities before any request", async () => {
    expect(await getPublicReleaseList("../acme", "widgets", "en")).toEqual({ kind: "notFound" });
    expect(fetcher).not.toHaveBeenCalled();
  });
  it.each([undefined, null, {}, { id: 123 }, { id: "../widgets" }, { id: "acme/widgets" }, { id: "acme.widgets.extra" }])(
    "requires an API-provided canonical identity even for an empty list: %j", async metadata => {
      fetcher.mockResolvedValueOnce(json({ metadata, releases: {} }));
      expect(await getPublicReleaseList("acme", "widgets", "en")).toEqual({ kind: "unavailable" });
    });
});
const fetcher = vi.fn();
beforeEach(() => {
  vi.stubEnv("NEXT_PUBLIC_REGISTRY_BASE_URL", "https://registry.example.test");
  vi.stubGlobal("fetch", fetcher);
  fetcher.mockReset();
  fetcher.mockImplementation(async (request: Request) => request.url.endsWith("/Package.swift")
    ? new Response("// swift-tools-version:6.0\nimport PackageDescription", {
      headers: { "Content-Type": "text/x-swift", "Content-Version": "1" },
    }) : json(metadata()));
});
afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); });

describe("public release reads", () => {
  it("uses real metadata and manifest without dashboard credentials or redirects", async () => {
    const result = await getPublicRelease("ACME", "Widgets", "1.2.0", "en");
    expect(result).toEqual({ kind: "found", release: { id: "acme.widgets", version: "1.2.0", checksum,
      publishedAt: "2026-10-16T00:00:00Z", archiveURL: "https://registry.example.test/acme/widgets/1.2.0.zip",
      manifest: "// swift-tools-version:6.0\nimport PackageDescription" } });
    expect(fetcher).toHaveBeenCalledTimes(2);
    for (const [request] of fetcher.mock.calls) {
      expect(request.cache).toBe("no-store"); expect(request.redirect).toBe("manual");
      expect(request.credentials).toBe("omit"); expect(request.signal).toBeDefined();
      expect(request.headers.has("Authorization")).toBe(false); expect(request.headers.has("Cookie")).toBe(false);
    }
    expect(fetcher.mock.calls[0][0].headers.get("Accept")).toBe("application/vnd.swift.registry.v1+json");
  });

  it.each(["", ".", "..", "../acme", "a/b", "a%2fb", "a\n"])("rejects unsafe scope %s before fetching", async (scope) => {
    expect(await getPublicRelease(scope, "widgets", "1.2.0", "en")).toEqual({ kind: "notFound" });
    expect(fetcher).not.toHaveBeenCalled();
  });
  it.each(["", ".", "..", "1.2.0/Package.swift", "1.2.0%2f"])("rejects unsafe version %s before fetching", async (version) => {
    expect(await getPublicRelease("acme", "widgets", version, "en")).toEqual({ kind: "notFound" });
    expect(fetcher).not.toHaveBeenCalled();
  });
  it.each([
    ["-acme", "widgets", "1.2.0"], ["a--b", "widgets", "1.2.0"], ["K", "widgets", "1.2.0"],
    ["a".repeat(40), "widgets", "1.2.0"], ["acme", "w".repeat(101), "1.2.0"],
    ["acme", "widgets", "1.2"], ["acme", "widgets", "01.2.0"], ["acme", "widgets", "1.2.0-01"],
  ])("lets Core reject the safe domain input %s/%s/%s", async (scope, name, version) => {
    fetcher.mockImplementation(async () => problem(400));
    expect(await getPublicRelease(scope, name, version, "en")).toEqual({ kind: "notFound" });
    expect(fetcher).toHaveBeenCalledTimes(1);
    expect(fetcher.mock.calls[0][0].url).toBe(`https://registry.example.test/${encodeURIComponent(scope)}/${encodeURIComponent(name)}/${encodeURIComponent(version)}`);
  });
  it.each(["1.2.0.json", "1.2.0+ios"])("sends raw alias %s to Core and uses returned canonical metadata", async version => {
    const result = await getPublicRelease("ACME", "Widgets", version, "en");
    expect(result.kind).toBe("found");
    if (result.kind === "found") expect(result.release).toMatchObject({ id: "acme.widgets", version: "1.2.0",
      archiveURL: "https://registry.example.test/acme/widgets/1.2.0.zip" });
    expect(fetcher.mock.calls[0][0].url).toBe(`https://registry.example.test/ACME/Widgets/${encodeURIComponent(version)}`);
    expect(fetcher.mock.calls[1][0].url).toBe("https://registry.example.test/acme/widgets/1.2.0/Package.swift");
  });
  it.each([[400, "notFound"], [404, "notFound"], [410, "gone"], [500, "unavailable"], [503, "unavailable"]] as const)("preserves recognized HTTP %s meaning", async (status, kind) => {
    fetcher.mockResolvedValue(problem(status));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind });
    expect(fetcher).toHaveBeenCalledTimes(1);
  });
  it.each([
    { ...metadata(), id: "other.widgets" }, { ...metadata(), version: "9.0.0" },
    { ...metadata(), resources: "not-an-array" }, { ...metadata(), publishedAt: 123 },
    { ...metadata(), publishedAt: "2026-02-31T00:00:00Z" },
    { ...metadata(), resources: [{ name: "source-archive", type: "application/zip", checksum: "bad" }] },
    { ...metadata(), resources: [...metadata().resources, ...metadata().resources] },
  ])("refuses mismatched or malformed metadata", async (value) => {
    fetcher.mockResolvedValue(json(value));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
    expect(fetcher).toHaveBeenCalledTimes(1);
  });
  it("does not fabricate an archive or manifest when optional resources are absent", async () => {
    fetcher.mockResolvedValueOnce(json({ ...metadata(), resources: [], publishedAt: undefined }))
      .mockResolvedValueOnce(problem(404));
    const result = await getPublicRelease("acme", "widgets", "1.2.0", "en");
    expect(result.kind).toBe("found");
    if (result.kind === "found") expect(result.release).toMatchObject({ checksum: null, archiveURL: null, manifest: null, publishedAt: null });
  });
  it.each(["metadata", "manifest"] as const)("rejects a suffix lookalike media type for %s", async (part) => {
    if (part === "manifest") fetcher.mockResolvedValueOnce(json(metadata()));
    fetcher.mockResolvedValueOnce(new Response(part === "metadata" ? JSON.stringify(metadata()) : "import PackageDescription", {
      headers: { "Content-Type": part === "metadata" ? "application/json-invalid" : "text/x-swift-invalid", "Content-Version": "1" },
    }));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
  });

  it("accepts case-insensitive media types with charset parameters", async () => {
    fetcher.mockResolvedValueOnce(new Response(JSON.stringify(metadata()), {
      headers: { "Content-Type": "Application/JSON; charset=utf-8", "Content-Version": "1" },
    })).mockResolvedValueOnce(new Response("import PackageDescription", {
      headers: { "Content-Type": "Text/X-Swift; charset=utf-8", "Content-Version": "1" },
    }));
    expect((await getPublicRelease("acme", "widgets", "1.2.0", "en")).kind).toBe("found");
  });

  it("does not follow an upstream redirect", async () => {
    fetcher.mockResolvedValue(new Response(null, { status: 302, headers: { Location: "https://other.test/secret" } }));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
    expect(fetcher).toHaveBeenCalledTimes(1);
  });
  it.each(["https://user:secret@registry.test", "https://registry.test/path", "https://registry.test?token=x", "file:///tmp/registry", "http://registry.test:0"])("refuses unsafe configured origin", async (origin) => {
    vi.stubEnv("NEXT_PUBLIC_REGISTRY_BASE_URL", origin);
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
    expect(fetcher).not.toHaveBeenCalled();
  });
  it("bounds a streamed body even without Content-Length", async () => {
    let cancelled = false;
    fetcher.mockResolvedValue(new Response(new ReadableStream({
      start(controller) { controller.enqueue(new Uint8Array(4 * 1024 * 1024 + 1)); },
      cancel() { cancelled = true; },
    }), { headers: { "Content-Type": "application/json", "Content-Version": "1" } }));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
    expect(cancelled).toBe(true);
  });
  it.each([" https://registry.example.test", "https://registry.example.test/..", "https://registry.example.test///",
    "https://registry.example.test\\", "https://registry.example.test?", "https://registry.example.test#"])("rejects normalized configured origins: %s", async origin => {
    vi.stubEnv("NEXT_PUBLIC_REGISTRY_BASE_URL", origin);
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
    expect(fetcher).not.toHaveBeenCalled();
  });
  it("requires HTTPS in production while retaining local HTTP development", async () => {
    vi.stubEnv("NEXT_PUBLIC_REGISTRY_BASE_URL", "http://registry.example.test");
    vi.stubEnv("NODE_ENV", "production");
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
    expect(fetcher).not.toHaveBeenCalled();
    vi.stubEnv("NODE_ENV", "development");
    expect((await getPublicRelease("acme", "widgets", "1.2.0", "en")).kind).toBe("found");
  });
});

describe("public release problem provenance", () => {
  it.each(["detail", "manifest", "list"])("keeps versioned throttling distinct for %s", async part => {
    if (part === "manifest") fetcher.mockResolvedValueOnce(json(metadata()));
    const response = () => new Response(JSON.stringify({ status: 429, type: "about:blank", title: "Too Many Requests" }), {
      status: 429, headers: { "Content-Version": "1", "Content-Type": "application/problem+json", "Retry-After": "60" },
    });
    fetcher.mockImplementation(async () => response());
    const result = part === "list" ? await getPublicReleaseList("acme", "widgets", "en") : await getPublicRelease("acme", "widgets", "1.2.0", "en");
    expect(result).toEqual({ kind: "rateLimited", retryAfter: 60 });
    expect(fetcher).toHaveBeenCalledTimes(part === "manifest" ? 2 : 1);
  });
  it.each(["0", "1.5", "unknown", "999999999999999999999"])("does not invent a retry time from %s", async retry => {
    fetcher.mockResolvedValue(new Response(JSON.stringify({ status: 429 }), { status: 429,
      headers: { "Content-Version": "1", "Content-Type": "application/problem+json", "Retry-After": retry } }));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "rateLimited", retryAfter: null });
  });
  it.each(["version", "status"])("rejects an unsupported throttle %s", async part => {
    fetcher.mockResolvedValue(new Response(JSON.stringify({ status: part === "status" ? 503 : 429 }), { status: 429,
      headers: { "Content-Version": part === "version" ? "2" : "1", "Content-Type": "application/problem+json" } }));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
  });
  it.each([400, 404, 410, 422])("keeps unrecognized HTTP %s unavailable", async status => {
    for (const body of [{ status, type: "about:blank" }, { status, type: "urn:example:unknown" }, { status }]) {
      fetcher.mockImplementation(async () => new Response(JSON.stringify(body), { status,
        headers: { "Content-Type": "application/problem+json", "Content-Version": "1" } }));
      expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
      expect(await getPublicReleaseList("acme", "widgets", "en")).toEqual({ kind: "unavailable" });
    }
  });
  it.each(["version", "media", "status"])("requires matching problem %s", async part => {
    const response = problem(404);
    if (part === "version") response.headers.delete("Content-Version");
    if (part === "media") response.headers.set("Content-Type", "application/json");
    fetcher.mockResolvedValue(part === "status" ? new Response(JSON.stringify({ status: 503,
      type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found" }), { status: 404, headers: response.headers }) : response);
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
  });
  it("does not turn an unrecognized manifest404 into optional absence", async () => {
    fetcher.mockResolvedValueOnce(json(metadata())).mockResolvedValueOnce(json({}, 404));
    expect(await getPublicRelease("acme", "widgets", "1.2.0", "en")).toEqual({ kind: "unavailable" });
  });
});

describe("public release navigation cancellation", () => {
  it("does not require the newer AbortSignal.any API", async () => {
    const descriptor = Object.getOwnPropertyDescriptor(AbortSignal, "any");
    Object.defineProperty(AbortSignal, "any", { value: undefined, configurable: true });
    try {
      const caller = new AbortController();
      expect((await getPublicRelease("acme", "widgets", "1.2.0", "en", caller.signal)).kind).toBe("found");
    } finally {
      if (descriptor) Object.defineProperty(AbortSignal, "any", descriptor);
      else Reflect.deleteProperty(AbortSignal, "any");
    }
  });
  it.each(["detail", "list"])("does not fetch an already cancelled %s request", async part => {
    const caller = new AbortController(); caller.abort();
    const result = part === "detail"
      ? await getPublicRelease("acme", "widgets", "1.2.0", "en", caller.signal)
      : await getPublicReleaseList("acme", "widgets", "en", caller.signal);
    expect(result).toEqual({ kind: "aborted" });
    expect(fetcher).not.toHaveBeenCalled();
  });
  it.each(["detail", "list"])("aborts the in-flight %s request without retries", async part => {
    const caller = new AbortController();
    let observed: AbortSignal | undefined;
    let release: () => void = () => {};
    let started: () => void = () => {};
    const ready = new Promise<void>(resolve => { started = resolve; });
    fetcher.mockImplementation((request: Request) => {
      observed = request.signal; started();
      return new Promise<Response>((_resolve, reject) => { release = () => reject(new DOMException("Cancelled", "AbortError")); });
    });
    const pending = part === "detail"
      ? getPublicRelease("acme", "widgets", "1.2.0", "en", caller.signal)
      : getPublicReleaseList("acme", "widgets", "en", caller.signal);
    await ready; caller.abort();
    let result;
    try { expect(observed?.aborted).toBe(true); }
    finally { release(); result = await pending; }
    expect(result).toEqual({ kind: "aborted" });
    expect(fetcher).toHaveBeenCalledTimes(1);
  });
});
