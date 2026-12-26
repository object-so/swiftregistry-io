// Run only against the local Playwright fixture servers. No AWS or production access.
import assert from "node:assert/strict";
import { documents, publicDocument } from "./routes.mjs";
import { template } from "./template.mjs";

const origin = new URL("http://127.0.0.1:3100");
origin.port = process.env.E2E_PORT || "3100";
const owner = "e2e-account-team-tokens-probe";
const other = "e2e-organization-roles-single";
const customer = "00000000-0000-0000-0000-0000000000a1";
const matrix = "00000000-0000-0000-0000-0000000000d1";
const config = template("fixture").Resources;
assert.equal(config.NoCache.Properties.CachePolicyConfig.MaxTTL, 0);
assert.equal(config.Distribution.Properties.DistributionConfig.DefaultCacheBehavior.TargetOriginId, "Web");
assert.equal(config.Documents.Properties.ResponseHeadersPolicyConfig.CustomHeadersConfig.Items[0].Value, "private, no-store");

let count = 0;
async function read(path, session, flight) {
  const url = new URL(path, origin);
  if (flight) url.search += (url.search ? "&" : "?") + "_rsc";
  const headers = { accept: flight ? "*/*" : "text/html" };
  if (flight) headers.rsc = "1";
  const edge = { method: "GET", uri: url.pathname,
    headers: Object.fromEntries(Object.entries(headers).map(([key, value]) => [key, { value }])),
    cookies: session ? { swr_session: { value: session } } : {},
    querystring: Object.fromEntries(url.searchParams) };
  assert.equal(publicDocument(edge, documents), false, path);
  if (session) headers.cookie = "swr_session=" + session;
  const response = await fetch(url, { headers, redirect: "manual" });
  const body = await response.text();
  assert.ok(!session || !body.includes(session), "session cookie in body");
  if (flight) assert.match(response.headers.get("content-type"), /^text\/x-component/);
  if (!path.startsWith("/api/") && !path.endsWith("/product")) {
    assert.match(response.headers.get("cache-control"), /private/);
    assert.match(response.headers.get("cache-control"), /no-store/);
  }
  count++;
  return { status: response.status, body };
}

for (const locale of ["ko", "en", "ja"]) {
  for (const flight of [false, true]) {
    const path = "/" + locale + "/dashboard?org=" + customer;
    const same = await read(path, owner, flight);
    assert.equal(same.status, 200);
    assert.match(same.body, /acme\.kit/);
    const denied = await read(path, other, flight);
    assert.equal(denied.status, flight ? 200 : 404);
    assert.match(denied.body, /NEXT_HTTP_ERROR_FALLBACK/);
    assert.doesNotMatch(denied.body, /Acme|acme\.kit/);
    const anonymous = await read(path, "", flight);
    assert.equal(anonymous.status, flight ? 200 : 307);
    assert.match(anonymous.body, /NEXT_REDIRECT/);
    assert.doesNotMatch(anonymous.body, /Acme|acme\.kit|Alex|dev@example\.com/);
    const selected = await read("/" + locale + "/dashboard?org=" + matrix, other, flight);
    assert.equal(selected.status, 200);
    assert.match(selected.body, /matrixowner\.fixture-kit/);
    assert.doesNotMatch(selected.body, /acme\.kit/);
    const product = await read("/" + locale + "/product", owner, flight);
    assert.equal(product.status, 200);
    assert.doesNotMatch(product.body, /acme\.kit|dev@example\.com/);
    const miss = await read("/" + locale + "/status/incidents/missing", "", flight);
    assert.equal(miss.status, flight ? 200 : 404);
    if (flight) assert.match(miss.body, /NEXT_HTTP_ERROR_FALLBACK/);
    else assert.match(miss.body, new RegExp('<main lang="' + locale + '"'));
  }
}
assert.equal((await read("/api/auth/me", "", false)).status, 401);
assert.equal((await read("/api/auth/me", owner, false)).status, 200);
console.log(count + " origin responses checked (localized HTML, Flight, API, two memberships and anonymous)");
