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
  return { status: 404, headers: { ...headers, "Content-Type": "application/problem+json" }, body: {
    status: 404, type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found", title: "Not Found",
  } };
}
