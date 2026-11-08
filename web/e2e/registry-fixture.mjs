// Synthetic public registry responses shared by initial document and browser reads.
export function registryFixture(path) {
  const headers = { "Content-Version": "1", "Cache-Control": "no-store" };
  if (path === "/acme/widgets") return {
    status: 200, headers: { ...headers, "Content-Type": "application/json" },
    body: { metadata: { id: "acme.widgets" }, releases: Object.fromEntries(["1.2.0", "1.1.0", "1.0.0"].map(version => [version, { url: `https://registry.example.test/acme/widgets/${version}` }])) },
  };
  if (path === "/acme/widgets/1.2.0") return {
    status: 200, headers: { ...headers, "Content-Type": "application/json" },
    body: { id: "acme.widgets", version: "1.2.0", metadata: {}, resources: [] },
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
