// Synthetic public registry responses shared by initial document and browser reads.
export function registryFixture(path) {
  const headers = { "Content-Version": "1", "Cache-Control": "no-store" };
  const url = new URL(path, "https://registry.example.test");
  if (url.pathname === "/search/catalog" || url.pathname === "/search") {
    const query = (url.searchParams.get("q") ?? "").trim().toLowerCase();
    const limit = Number(url.searchParams.get("limit") ?? 20);
    const offset = Number(url.searchParams.get("offset") ?? 0);
    const packages = [
      { identity: "acme.networkkit", summary: "Networking", latestVersion: "1.0.0" },
      { identity: "mona.linkedlist", summary: "연결 리스트", latestVersion: "1.0.0" },
      { identity: "swiftlang.collections", summary: "Collections", latestVersion: "1.0.0" },
    ];
    const matched = url.pathname === "/search/catalog" ? packages : packages.filter(item =>
      query && `${item.identity} ${item.summary}`.toLowerCase().includes(query));
    return { status: 200, headers: { ...headers, "Content-Type": "application/json" },
      body: { results: matched.slice(offset, offset + limit), total: matched.length, offset, limit } };
  }
  if (path === "/acme/widgets") return {
    status: 200, headers: { ...headers, "Content-Type": "application/json" },
    body: { metadata: { id: "acme.widgets" }, releases: Object.fromEntries(["1.2.0", "1.1.0", "1.0.0"].map(version => [version, { url: `https://registry.example.test/acme/widgets/${version}` }])) },
  };
  if (path === "/acme/widgets/1.2.0") return {
    status: 200, headers: { ...headers, "Content-Type": "application/json" },
    body: { id: "acme.widgets", version: "1.2.0", metadata: {}, resources: [] },
  };
  // Every optional field present, so the detail screen shows its populated state (#580, #607).
  if (path === "/acme/complete/2.1.0") return {
    status: 200, headers: { ...headers, "Content-Type": "application/json" },
    body: { id: "acme.complete", version: "2.1.0", publishedAt: "2026-11-01T09:30:00Z", metadata: {},
      resources: [{ name: "source-archive", type: "application/zip", checksum: "0123456789abcdef".repeat(4) }] },
  };
  if (path === "/acme/complete/2.1.0/Package.swift") return {
    status: 200, headers: { ...headers, "Content-Type": "text/x-swift" },
    body: `// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "complete",
    products: [.library(name: "Complete", targets: ["Complete"])],
    targets: [.target(name: "Complete"), .testTarget(name: "CompleteTests", dependencies: ["Complete"])]
)
`,
  };
  // Stable #578 UI states, shared by the SSR fixture and browser reads; not production data.
  if (path === "/acme/empty") return {
    status: 200, headers: { ...headers, "Content-Type": "application/json" },
    body: { metadata: { id: "acme.empty" }, releases: {} },
  };
  if (path === "/acme/unavailable") return {
    status: 503, headers: { ...headers, "Content-Type": "application/problem+json" },
    body: { status: 503, type: "about:blank", title: "Unavailable" },
  };
  if (path === "/acme/limited") return {
    status: 429, headers: { ...headers, "Content-Type": "application/problem+json", "Retry-After": "60" },
    body: { status: 429, type: "about:blank", title: "Too Many Requests" },
  };
  if (path === "/acme/withdrawn/1.0.0") return {
    status: 410, headers: { ...headers, "Content-Type": "application/problem+json" },
    body: { status: 410, type: "tag:swiftregistry.io,2026-10-16:registry-release-gone", title: "Gone" },
  };
  return { status: 404, headers: { ...headers, "Content-Type": "application/problem+json" }, body: {
    status: 404, type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found", title: "Not Found",
  } };
}
