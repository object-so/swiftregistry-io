import test from "node:test";
import assert from "node:assert/strict";
import { documents, publicDocument } from "./routes.mjs";
import { template } from "./template.mjs";

const view = { uri: "/ko", method: "GET", cookies: {}, querystring: {}, headers: { host: { value: "swiftregistry.io" } } };
test("only complete anonymous documents can select S3", () => {
  assert.equal(new Set(documents).size, 57);
  for (const uri of documents) {
    for (const method of ["GET", "HEAD"]) assert.ok(publicDocument({ ...view, uri, method }, documents));
  }
  for (const uri of ["/", "/ko/", "/es", "/en/login", "/en/invite", "/ko/dashboard", "/ja/operator",
    "/en/packages", "/en/packages/org/name/1.0", "/api/auth/me", "/ko/docs", "/ko/legal/terms",
    "/ko/status", "/ko/docs/../account", "/ko%2Fdocs", "/en.rsc"]) {
    assert.equal(publicDocument({ ...view, uri }, documents), false, uri);
  }
  for (const key of ["rsc", "next-router-state-tree", "next-action", "next-router-prefetch",
    "authorization", "cookie", "x-middleware-rewrite", "x-prerender-revalidate"]) {
    assert.equal(publicDocument({ ...view, headers: { [key]: { value: "1" } } }, documents), false, key);
  }
  for (const changes of [{ cookies: { swr_session: {} } }, { querystring: { _rsc: {} } },
    { querystring: { q: {} } }, { headers: { accept: { value: "text/x-component" } } }, { method: "POST" }]) {
    assert.equal(publicDocument({ ...view, ...changes }, documents), false);
  }
});

test("only assets are cached and the bucket requires distribution-scoped signed reads", () => {
  const resources = template("example").Resources;
  const config = resources.Distribution.Properties.DistributionConfig;
  assert.equal(config.Enabled, false);
  assert.equal(config.DefaultCacheBehavior.TargetOriginId, "Web");
  assert.deepEqual(config.DefaultCacheBehavior.CachePolicyId, { Ref: "NoCache" });
  assert.equal(resources.NoCache.Properties.CachePolicyConfig.MaxTTL, 0);
  assert.deepEqual(config.CacheBehaviors.map(item => item.PathPattern), ["/_next/static/*", "/fonts/*", "/brand/*"]);
  assert.ok(config.CustomErrorResponses.every(item => item.ErrorCachingMinTTL === 0 && !item.ResponseCode));
  assert.ok(Object.values(resources.Bucket.Properties.PublicAccessBlockConfiguration).every(Boolean));
  assert.equal(resources.Access.Properties.OriginAccessControlConfig.SigningBehavior, "always");
  const [grant] = resources.ReadOnly.Properties.PolicyDocument.Statement;
  assert.equal(grant.Action, "s3:GetObject");
  assert.match(grant.Condition.StringEquals["AWS:SourceArn"]["Fn::Sub"], /distribution\/\$\{Distribution\}$/);
});

test("deployed viewer function preserves dynamic URIs, Host, cookies and request headers", async () => {
  const { runInNewContext } = await import("node:vm");
  const { Route, Documents, Distribution } = template("fixture").Resources;
  const source = Route.Properties.FunctionCode;
  assert.ok(Buffer.byteLength(source) <= 10240);
  const calls = [];
  const cf = {
    selectRequestOriginById: id => calls.push(id),
    updateRequestOrigin: options => calls.push(options.hostHeader),
  };
  const handler = runInNewContext(source.replace("import cf from 'cloudfront';", "") + "\nhandler", { cf });
  assert.equal(handler({ request: structuredClone(view) }).uri, "/html/ko.html");
  assert.equal(calls.pop(), "PublicObjects");
  for (const extra of [
    { uri: "/en/docs", querystring: { q: { value: "example" } } },
    { uri: "/ja/dashboard", cookies: { swr_session: { value: "synthetic" } } },
    { uri: "/api/auth/me", headers: { ...view.headers, authorization: { value: "synthetic" } } },
    { uri: "/ko", headers: { ...view.headers, rsc: { value: "1" } } },
    { uri: "/en", method: "POST" },
    { uri: "/" },
  ]) {
    const request = { ...view, ...extra };
    assert.deepEqual(handler({ request: structuredClone(request) }), request);
    assert.equal(calls.pop(), "swiftregistry.io");
  }
  assert.equal(handler({ request: { ...view, headers: { host: { value: "app.swiftregistry.io" } } } }).statusCode, 403);
  assert.deepEqual(calls, []);
  assert.equal(Distribution.Properties.DistributionConfig.DefaultCacheBehavior.LambdaFunctionAssociations, undefined);
  assert.deepEqual(Documents.Properties.ResponseHeadersPolicyConfig.CustomHeadersConfig.Items,
    [{ Header: "Cache-Control", Value: "private, no-store", Override: true }]);
});
