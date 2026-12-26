# Public web delivery candidate

This directory is independent of the production pipeline. It creates files locally.
No command below creates AWS resources or changes DNS. The distribution starts disabled.

## Local checks

Use Node 24 and pnpm 9.15.4. Run the repository web checks with synthetic origins.
Use a clean standalone build from the same revision as the dynamic server. Never use a
test build, a pre-existing output tree or local environment files as release inputs.

```sh
node --test infra/aws/public-web/routes.test.mjs
node infra/aws/public-web/prepare.mjs web /path/to/new-output
node infra/aws/public-web/check-html.mjs web /path/to/new-output
```

With the local Playwright mock and Next servers listening on 3101 and 3100,
run `node infra/aws/public-web/check-origin.mjs` to compare HTML and Flight
responses for an owner, a different organization and an anonymous visitor.
The script sends synthetic fixture cookies only to loopback.

The output must be new. A failed preparation can leave partial files, which must never
be published. Review the generated CloudFormation JSON, manifest and files separately.
The manifest identifies the build and each object’s content type. Only the contents
of `objects/` belong under `releases/<build-id>/` in a dedicated private bucket.
Never upload the server tree, RSC payloads, logs or environment files
to this prefix. Use the manifest MIME types, including for HTML. The deployment unit
also requires the matching standalone image.

## Routing

Only swiftregistry.io uses this candidate. The app, registry, operator and alias hosts
keep their existing origins. The bare root and non-localized URLs go to middleware.
Exact anonymous GET/HEAD documents from the reviewed list use signed S3 reads.
The allowlist covers 19 paths in each of ko, en and ja. Assets use separate behaviors
without forwarding cookies, authorization or query strings. Asset TTL is at most one day.

The default behavior disables caching, including for document requests. Query strings,
cookies, authorization, Flight, Server Actions, account routes, docs search, legal
publication checks, packages and incidents go to the existing HTTPS ingress. Keep
the public Host for middleware and the existing API rewrites. The origin DNS name
must resolve directly to that ingress, never to this distribution. Confirm the origin
certificate, Host/SNI and trusted client IP handling before enabling any traffic.
Caddy must replace spoofable forwarded headers with one verified IP. Verify rate
limiting through the candidate before any cutover.

## Error handling and limits

Next owns status codes and localized HTML errors. The distribution has no
error-page mapping or SPA fallback. A public document miss registers localized
no-script content before Next emits the 404. Flight, API and authentication
responses keep their own error handling. Verify this on direct Next responses
after each framework change.

The template requires the public certificate ARN, origin hostname and current HSTS
duration. Confirm edge runtime compatibility, policy, cost, cache isolation and
error behavior before approval. Retain the old origin and artifacts for rollback.
Promotion, distribution changes and DNS require the existing release process and
separate authorization.
