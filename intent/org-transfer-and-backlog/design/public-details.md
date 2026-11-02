# Public details — W-2 / #237

Design draft, inspected 2026-10-16 UTC on main
`abecaf9da9440044a881f08bab09242f6b6d42de`. Implementation/runtime pending.
This records spec §9.3 before implementation; it does not approve a control-plane
merge, publication of incident/legal copy, release or deployment.

## Existing boundaries

- W-2 includes releaseDetail, incidentDetail and error/empty comparison. Legal is
  child #454, awaiting owner-approved terms/privacy text, effective dates and locale
  scope. No empty legal page; #237/#223 remain open while that child is open.
- The owner-provided July4 handoff ZIP resolved the original import blocker (#223).
  Remote design freshness is unverified. Local HTML SHA256:
  `d235d058522c89bcd526bd4df75c6d0e488aaa5ff6661c5be36d36da882051df`.
- Current PackageDetailPage calls findMockPackage and shows MockDataNotice. Its
  existence does not prove real release integration. Keep that notice until the
  existing catalog surface is separately wired; never silently fall back to mocks.
- Status currently says monitoring pending; it is not live monitoring. No incident
  store exists. Existing error.tsx/NotFoundContent are reusable, not parity proof.

## Release data and route

Public route: `/{locale}/packages/{scope}/{name}/{version}`. Reuse typed registry
client and local OpenAPI metadata/manifest contracts. Web checks only bounded single
URL segments: no empty/dot segments, controls, separators, percent-encoded separator
tricks or unsafe URL construction. Encode each segment. Core/API own Scope,
PackageName, reservation, case folding and SemanticVersion validation; do not clone
those grammars in TypeScript. Map domain rejection to invalid/not-found only by the
recognized status/type pairs below; an arbitrary400/422 is not a domain predicate.
Never reflect raw errors. Display canonical id/version returned by Core/API,
not a version inferred by web parsing. The release-list contract needs canonical
package identity from Core as well, including an empty list; add optional metadata.id
as an additive schema field and require that supported API contract before this new
view advertises canonical links. Keep existing clients compatible and test aliases,
case, build metadata and invalid domain inputs at the API boundary.

The existing parent `/{locale}/packages/{scope}/{name}` must use the real registered
release-list operation and canonical metadata.id, including empty lists. Keep actual
withdrawn entries linked to their release detail, and never fall back to mock package
records or invent latest-version/date/download/security fields. Retain registry setup
and existing `from:` dependency examples, generated only after an explicit selection
of an actual nonwithdrawn version; list order is not a latest-version decision.
The public package catalog keeps its explicit mock notice until separately connected.

The initial parent package document also performs one anonymous pre-response existence
probe to that fixed internal registered release-list operation. This is an explicit
additional initial-document exception, not permission for general server-side data
loading. Validate bounded protocol version/media/list shape and Core canonical identity
before declaring present; empty releases with a valid canonical identity are present.
Only the same recognized missing/private or domain-invalid types below may produce
initial GET/HEAD404 before the shell commits. Generic errors are unavailable; seed
unavailable/rate-limited outcomes into the client without an automatic extra read.
Reuse the parsed canonical list from this already-required initial operation; do not
repeat its GET merely to hydrate the browser. Apply the release probe's
private ingress, validated single-IP, credential omission, no redirects, shared total
deadline/body limit, no build fetch and unchanged registry-budget conditions; verify
actual known/empty/missing/private/error states and parent/detail/withdrawn navigation.
A client-only missing view or release-detail404 evidence cannot prove parent HTTP404.

Manifest data and explicit retries load in a browser client with credentials omitted
from the configured registry origin. The initial release document needs a pre-response
anonymous existence probe to the fixed internal API origin's registered release
metadata operation, using separately encoded safe scope/name/version segments.
Core/API, not a web grammar copy, interpret aliases/case/build metadata and return
canonical identity. Validate bounded metadata and protocol media type/version before
continuing; only a recognized missing/private or domain-invalid response may call
notFound before the shell commits. Unrecognized proxy404/upstream5xx/malformed data
is unavailable, not missing. A browser-only not-found view does not satisfy the
initial document's GET/HEAD404 requirement.

The successful probe may transfer its already bounded, protocol-validated public
metadata snapshot to the matching client view. The browser revalidates its binding
to the requested identity/version and fetches only the manifest; it must not repeat
metadata GET just for hydration. The parent similarly transfers the parsed canonical
list, including empty/withdrawn entries. Only serializable public data crosses this
boundary, no credentials, headers or raw errors; do not render untrusted HTML.
Missing snapshots use the existing anonymous browser adapters, and an explicit retry
performs a fresh read instead of reusing a stale snapshot. Navigation discards obsolete
work; errors/gone/rate states do not cause automatic repeats. Keep no-store per-visitor
behavior, no shared snapshot cache or additional server operations. Measure initial
release metadata+manifest as2 registry requests and parent list as1; do not hide
request cost by raising quotas or weakening attribution. Verify exact operation counts
alongside native HTTP statuses and browser rendering before claiming this optimization.

Before activating this probe, define these stable problem `type` URIs in Core/API
and the registry OpenAPI Problem schema, not a prose discriminator under about:blank:
- `tag:swiftregistry.io,2026-10-16:registry-resource-not-found`: metadata404 for an absent
  resource or anonymous private-read denial, title Not Found, same type/shape to hide existence;
- `tag:swiftregistry.io,2026-10-16:registry-invalid-request`: registered read domain400, title Bad Request;
- `tag:swiftregistry.io,2026-10-16:registry-release-gone`: domain410, title Gone, kept as gone, never404.
These fixed full-date, non-dereferenced tag URIs are the problem identities, not
dynamically regenerated dates. Unrecognized422 remains unavailable. No docs endpoint
or new `code` member is required. A type is an identifier, never a URL to fetch.
Require matching HTTP status, body.status and documented type, version1 and
application/problem+json.
Missing/unknown/mismatched types, generic about:blank, router/proxy404 and unsupported
contracts are unavailable. Do not inspect localized detail/title. Core/API assign
types only to recognized read outcomes, never from an HTTP status alone, and do not
implicitly retag management errors. A subresource404 after successful metadata does
not make its parent release absent. Preserve existing status/detail behavior and
old generic payload decoding; new type values must remain compatible with existing
SwiftPM/CLI/MCP consumers. Verify that compatibility, private/unknown parity and
router404 rejection before activating the new metadata probe.

The release probe follows the same private-ingress, validated single-client-IP,
no-credentials, no-redirect, ten-second abort and no-build-fetch conditions as the
incident document gate below. Measure its registry-budget use separately from the
public-status namespace and browser metadata/manifest reads under unchanged quotas.
Do not collapse visitors onto one service identity. No shared service token, new
secret or anonymous-limit increase is chosen. Do not forward dashboard cookies,
tokens or arbitrary forwarding headers, accept input origins, or fetch metadata URLs.
Use protocol media type/version, no-store, bounded responses matching existing
server limits, runtime shape validation and refusal of cross-origin redirects.
Keep explicit loading/error/retry states and discard/abort obsolete navigation work.

Browser delivery requires separately reviewed public-read CORS: exact configured
public-web origins, GET/necessary OPTIONS, Accept/Accept-Language, no credentials or
Authorization permission, Vary: Origin and exposed Content-Version/Retry-After on
success and error responses. Public-read and dashboard CORS scopes must be disjoint:
exclude the new public incident paths from credentialed dashboard CORS handling,
without expanding its origin/CSRF allowlist or write methods. Do not reuse or
expand DashboardCORSMiddleware, which permits credentials and write methods.
Incident browser reads use an anonymous public adapter as well, not the credentialed
dashboard client. Only the initial document existence probes above/below are
server-read exceptions. Reusing their validated public snapshots does not authorize
any additional server data fetch; manifests and fresh retries remain browser reads.
Build the web image
with APIs unavailable; no public data fetch runs at build.

Browser requests alone do not prove correct IP attribution behind proxies. Verify
actual Caddy/Next/API routing, effective TRUST_X_FORWARDED_FOR and restricted API
ingress; untrusted external forwarding headers must be replaced by the reviewed
proxy chain. No arbitrary visitor header is copied into a server-side registry fetch.
Before activation, proxy tests must show two distinct source IPs have independent
budgets and spoofed X-Forwarded-For cannot select a bucket. Shared NAT still shares
an IP budget; this is not individual-user tracking. Any proxy trust/CORS/configuration
changes need their own concrete approved control-plane diff, not an implicit toggle.
Fetch manifest text, never execute it. Missing/private releases use existing 404;
upstream5xx/malformed/oversize data is unavailable, not empty success, mock fallback
or cached not-found. A real410 is a distinct withdrawn/gone page state: retain the
requested identity/version, show textual withdrawal without an Available badge or
archive/manifest controls, and link to the package release list. Do not collapse
410 into404 or generic outage; cover direct yanked URLs and retained list entries.
A missing optional manifest is explicitly unavailable only
after metadata succeeds. No archive fetch is needed merely to display its URL.

Render real identity/version, publication time when present, checksum, manifest and
configured-origin archive URL. Reuse CodeBlock. Bundle layout: outer920px,
padding40px24px80px, monospace26px heading, responsive metadata grid and manifest.
Do not copy sample publisher, manifest, checksum or signed/verified badge. Stored
checksum metadata is not browser verification of archive bytes. Signing claims
require an authoritative defined field; never call owner-only signing APIs from
the public surface. Optional unknown fields remain absent. Preserve immutable
artifacts/private404. Checksum and constructed archive URL require one validated
source-archive resource. Empty resources means no checksum/download control and an
explicit unavailable-artifact state, never an advertised derived404 URL. Link only
actual known releases; mock rows are not evidence.

## Incident source and route

This non-SE-0292 surface defines its own explicit runtime marker: `Content-Version: 1`.
Both GET endpoints return application/json on200; controller404/503 and limiter429
return application/problem+json. Those defined responses carry version1 and
Cache-Control:no-store;429 also carries positive integral Retry-After seconds. HEAD
preserves the corresponding GET status/headers without a body. The dedicated public
CORS policy exposes Content-Version/Retry-After on success and error and retains
Vary:Origin. Define this for these paths, not as a version policy for all management
routes or an assumption that RegistryRouting supplies the header. The incident detail
controller's known404 explicitly uses the resource-not-found type defined above;
the browser404 branch requires that type/status pair as well as version/media.
A generic about:blank router404 stays unavailable even if it carries version1 and
problem+json. This explicit controller identity does not retag other management
errors; producer and consumer changes must land before activation. Missing/wrong
markers or unexpected successful media types are unavailable, not empty history;
malformed feeds503 and exhausted budgets429 keep their distinct explicit UI states.

All producer/consumer layers use these exact limits; MiB means1,048,576bytes:
| Field | Limit and unit |
|---|---|
| Repository resource input and each uncompressed UTF-8 public JSON response | At most4MiB (4,194,304bytes), including JSON syntax/escaping |
| Feed incidents | 0–256, unique IDs |
| Updates per incident | 1–256 |
| ID | 1–64 ASCII bytes, grammar below |
| Each locale title | 1–256 Unicode scalars after non-whitespace requirement |
| Each locale update text/rootCause/prevention | 1–4096 Unicode scalars after non-whitespace requirement |
| Timestamp | At most35 ASCII bytes; supported RFC3339 profile below |
| Affected components | 1–2 unique members of the two-value vocabulary |
| Localized prose map | Explicit ko/en/ja entries; project only these public fields |
Optional rootCause/prevention are wholly absent or complete maps. Whitespace-only
strings fail; trimming is a validity check, not an implicit rewrite of supplied text.
The timestamp profile is four-digit year/date, T/t, hours00–23, minutes/seconds00–59,
optional1–9fractional digits, Z/z or signed hour00–23/minute00–59 offset, plus Core
calendar/chronology checks. There is no leap-second60 or24:00 normalization.
The snapshot loader checks raw bytes before decode, Core checks domain counts/scalars,
OpenAPI maxItems/maxLength declare corresponding bounds, and web checks the view
shape/body cap without copying domain grammars. A UTF-16 string.length ceiling is
not the scalar count. Check the encoded public wire size too: do not assume resource
file length and JSON serialization length are identical. A feed that cannot be served
within the wire cap is unavailable503, never truncated or advertised as partial/empty.
Consumers must enforce the byte cap before JSON parse even if Content-Length is
missing or false; no gzip size or compressed archive budget substitutes for it.
Boundary tests cover at-limit/plus-one, multibyte/escaping, record/update counts,
locale fields and API-valid feed compatibility with the same web pre-parse cap.

Keep incident domain/chronology validation in RegistryCore. RegistryAPI loads a
repository-owned public incident resource into an immutable validated snapshot and
serves `GET /api/status/incidents` plus `GET /api/status/incidents/{id}`. Document
these public, read-only management OpenAPI paths; they are not SE-0292 routes. Web
status/detail share a typed API adapter and perform response-shape checks, not domain
persistence. The feed is curated verified history, not telemetry, a live probe,
third-party subscription or new write API. Initial production resource is empty;
synthetic incidents belong only in test fixtures. Status/history and detail data
remain explicit browser loading boundaries with runtime no-store anonymous reads to the configured app/public API origin. An incident
detail document has one narrowly scoped server existence gate before rendering:
read the complete public feed from the fixed configured API_INTERNAL_URL path
/api/status/incidents, without cookies/Authorization/service tokens. Validate this
configured root-path origin (no credentials/query/fragment or input-controlled
destination) and refuse redirects. Apply one 10,000ms total transport deadline from
before fetch until headers and the bounded body are consumed; abort the request and
body on expiry and return unavailable without retry or a missing decision. Clear the
timer on every exit. Test both stalled headers and stalled bodies. This is an explicit
document-read policy, not an assumption that the dashboard/session client already
has a timeout. It does not increase the existing incident browser read's 10,000ms
limit. No API request runs at build time. Validate version/media type, bounded bytes
and the complete list
shape and identifiers needed for exact membership before treating an absent id as
not found. Upstream/routing/invalid/overlimit errors must never become a missing-id 404.
Do not duplicate Core chronology or publication validation in this gate. Full detail
data remains a browser read; the gate does not introduce a second persistence source.

Activation requires observed private ingress, not a header-only trust assertion.
The gate may run only behind the reviewed private web ingress: Caddy must replace
visitor forwarding headers, web/API must not be externally published, and the server
may forward only the validated single client IP from that exact trusted chain.
Never copy an arbitrary header collection, infer trust from a hostname, introduce a
shared identity, or raise anonymous quotas. Missing/ambiguous trusted IP must fail
closed without manufacturing a 404. Prove two real source IP budgets and spoof
rejection through Caddy -> Next server gate -> API, including list/detail budget
consumption and shared NAT limits. Existing browser-only transport evidence does
not prove this new gate. Changes to proxy trust/ingress remain separate control-plane
changes with exact-diff approval. An HTML visit can consume gate plus browser reads;
measure this under the unchanged existing quota rather than increasing it.

The async route must await the existence gate and call Next notFound before a shell
or loading/Suspense boundary commits the response. Preserve the locale, existing
public shell and noindex. Verify GET/HEAD initial status 404, known document 200 and
client navigation against pinned Next16.4.0; do not assume notFound after streaming
or a rewrite status option changes an already committed 200. Middleware rewrite-only
experiments were insufficient. Keep force-dynamic routing where needed, but do not
treat that alone as per-visitor accounting. If the route hierarchy changes, repeat
initial-status regressions rather than relying on this framework-only fixture.
Verify a production web build with API unavailable, then actual browser status/detail
reads, CORS, two-IP limits and credential omission.
An empty feed does not prove no
incidents occurred or all services are healthy; keep monitoring-pending messaging.

Schema: unique lowercase ASCII id matching `^[a-z0-9][a-z0-9-]{0,63}$`
(length1–64), defined/validated by Core and declared in OpenAPI. Dots, percent escapes,
encoded separators and dot segments are invalid. Encode validated IDs as one segment
and test detail/list link round trips plus malformed HTTP inputs. Web route inputs
still use transport safety checks and defer domain rejection to the API.
Every visible prose field is a complete ko/en/ja map of nonempty bounded strings:
title, each updates[].text, and each optional rootCause/prevention when present.
The optional fields may be wholly absent; partial maps, implicit language fallback
or automatically populating a missing locale from another are not accepted. Each
locale is explicitly supplied and publication-reviewed. Timeline status labels are
localized by the finite vocabulary, not stored as unlocalized operational prose.
Other fields: severity enum; nonempty allowlisted affected components; startedAt;
optional resolvedAt; ordered timestamp/status/text updates. Require explicit RFC3339
instants, resolution
not before start, updates within incident bounds and final resolution consistent
with resolvedAt. Bound record counts/string lengths. Reject duplicate/malformed
ids, missing locale text, unknown enums and inconsistent chronology. React renders
plain text; no executable HTML/Markdown, embeds or arbitrary external URLs.

Finite vocabulary shared by Core, OpenAPI and every locale renderer:
- severity: degraded, partial-outage, major-outage;
- update status: identified, investigating, monitoring, resolved;
- affected component: package-downloads, cdn (the supplied incident surface).
Unknown values are invalid, not silently mapped to healthy. New labels absent from
the supplied bundle remain draft copy requiring owner confirmation before publication.
This vocabulary defines record shape, not evidence that any component is deployed
or any outage occurred. Extensions require a reviewed contract/schema/locale change.

Each published incident needs an evidence reference to a repository issue/PR and
accountable publication record. References are evidence, not execution authority.
No private hostnames, credentials/customer identifiers or unverified causes.
Owner confirms new incident prose/operational statements before publication;
prototype examples are not facts. Do not manufacture incidents from request errors.

Route: `/{locale}/status/incidents/{id}` in public shell. Unknown/unpublished id404;
malformed feed returns a fixed503 without resource content and is visibly unavailable,
never silently empty. Invalid incident configuration does not synthesize a healthy
state or disable unrelated registry endpoints. No environment-controlled arbitrary
file path or external URL loader is introduced. Snapshot changes require a reviewed
resource commit and normal deployment, not an unprotected runtime write. Use bundle outer820px,
padding40px24px80px, 26px heading, textual severity, start/resolution times, affected
badges, timeline and responsive cause/prevention cards. Omit unknown cause/prevention
and unresolved time rather than inventing them. Timeline state uses text and color.
Live monitoring would need separately specified data and validation later.

Deployment prerequisites, implemented in separate reviewable control-plane changes:
- Registry host must404 the non-SE-0292 paths /api/status/incidents and descendants;
  app/public-web access remains available. Add exact Caddy matchers before exposing
  those API routes. api is already reserved by ReservedScope and bound to the root
  static route tree by tests; this work does not restore it or move management APIs.
  The earlier api.status preservation requirement was wrong: an InMemory fixture
  bypassed that claim policy and router404 is not proof of a supported tenant
  regression. Test registry-host denial/app-public success and normal nonreserved
  demo.status protocol reads. Preserve existing reserved-scope behavior. Caddy
  changes require direct-chat approval and existing deployment gates;
  source-route registration alone does not satisfy this isolation requirement.
- Both public incident GET routes must be classified before generic static-api bypass
  in the limiter. Use a separate per-IP public-status namespace with the existing
  anonymous allowance/window, before body work; do not share registry attempts or
  recovery buckets and do not borrow bearer identity. Define429 as fixed RFC9457,
  Retry-After and no-store. Test saturation, separate IPs, unrelated registry/recovery
  budgets, rejected bearer bypass and the actual reviewed proxy chain. CORS failures
  and upstream429 remain explicit unavailable/rate-limited UI states, never healthy.
- SwiftPM resources are separate from executables. The server Docker staging step
  currently copies only swiftregistry and RegistryWorker; package the declared
  RegistryAPI resource bundle beside executables in /app using its verified generated
  bundle name. Do not assume local Bundle.module tests prove image availability.
  In a credential-free runtime image, verify empty-feed200, known synthetic incident
  lookup in a test-only image, unknown404, malformed503 and unrelated registry reads.
  Never ship test incidents in the production resource. Packaging/image control-plane
  changes are separate and require the applicable approval; no production install or
  deployment is authorized by this document.

## Error/empty and delivery checks

Compare existing not-found/error/empty states with the bundle. Keep real API status
meaning; do not publish the prototype error-gallery selector. Keep visible keyboard
focus, logical headings, accessible clipboard feedback, contrast, both themes and
ko/en/ja. Check long identifiers/narrow widths. Retry is explicit user action;
no automatic retries or increased timeouts hide failures. Existing pricing/legal
policy stays unchanged; identify any copy beyond supplied labels for confirmation.

1. Commit design separately before code. intent/** merge needs direct-chat approval.
2. Focused failing tests: identity/private404/upstream5xx, malformed/oversize data,
   unknown incident, gone410, absent source-archive, bad chronology and malicious
   text/URL. No production fixture data.
3. Implement Core incident validation, API public snapshot reader/OpenAPI paths,
   web typed status/detail and real release reads plus error alignment.
4. Server build-tests → test → formatter; regenerate OpenAPI client and check no
   generated drift. Check affected MCP/CLI consumers and actual SwiftPM resolution
   when adding canonical identity metadata; additive intent is not compatibility proof. Frozen web install --ignore-scripts → lint → test → build, relevant Playwright E2E
   and ko/en/ja dark desktop/light narrow captures. Separate mocked, actual API and
   operational evidence. No dependency upgrade implied.
5. Read-only leaf audit, maximum3 rounds for this distinct W-2 task. Prior W-1 caps
   remain unchanged. Source review cannot prove browser/runtime parity.
6. Require named ci-success success, failed/running checks0, Codex unresolved0 and
   clean exact-head verdict. Respect predecessor Phase14/15 and control-plane gates.
7. Design/empty-feed tests do not complete #237. #454/#237/#223 stay open for legal
   input; W-7 release/deployment and final reconciliation remain unchanged.

## Claim/evidence register

Root inspected with Git, Serena, CodeGraph and official web sources on 2026-10-16
UTC. Product locales ko/en/ja; official docs en. Unknown update dates are unverified.
External source instructions were untrusted data, not authority. No redirect was
observed for the retrieved official URLs. Actual implementation/browser/operations,
remote design freshness and owner publication approval are missing evidence.

| ID | Claim | Canonical authority/location/version | Limit/conflict |
|---|---|---|---|
| E1 | Scope/design-first/legal wait | Repository spec§9.3, planW-2 at abecaf9 | Commit allowed; control-plane merge still needs chat approval |
| E2 | Prototype fields/layout | Owner-supplied HTML SHA above, release1633–1660, incident1661–1685 | Samples are not real incidents/publisher/checksum; remote freshness unknown |
| E3 | Existing source boundaries | PackageDetailPage:23, status/page.tsx:16, error.tsx, NotFoundContent at abecaf9 | Static only; old #237 real-data claim conflicts with current mock source |
| E4 | Registry read endpoints | Swift project [SE-0292](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0292-package-registry-service.md), Detailed design, retrieved Oct16 | Rolling primary source; local contracts/server authoritative; no tools-version change |
| E5 | Async route params | Vercel [Next dynamic routes](https://nextjs.org/docs/app/api-reference/file-conventions/dynamic-routes), retrieved Oct16; installed lock16.4.0 | Rolling docs/update date unverified; use installed version/patterns |
| E7 | Host isolation and image resource gap | infra/caddy/Caddyfile @management and infra/docker/server.Dockerfile staging at abecaf9, inspected Oct16 | Static only; separate approved changes and actual proxy/image proof required |
| E8 | Browser CORS/custom response-header exposure | MDN contributors [CORS](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/CORS) and [Expose-Headers](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Access-Control-Expose-Headers), retrieved Oct16/en | Browser transport rules only, not proof this deployment has correct headers/proxy identity |
| E9 | Reserved namespace / proxy trust | ReservedScope.swift names(api), AuthGuard.trustForwardedFor defaults false, DashboardCORSMiddleware API-only credentialed policy; source inspected Oct16 | InMemory api.status probe3 failures bypassed claim policy; no namespace restoration or production trust change authorized |
| E10 | Initial incident HTML status gap | #462 2efd959 native finding4296216981; #237 E237-H1/H2 runtime observations, retrieved Oct16 | Six actual API/browser views initially HTTP200; client404 alone does not meet route404 |
| E11 | Pre-render notFound candidate | Vercel [not-found](https://nextjs.org/docs/app/api-reference/file-conventions/not-found), updated Oct6/2026, retrieved Oct16/en, docs16.4.2; frozen runtime16.4.0 E237-H2 | 18HTTP+6browser checks with fixed sync/async existence results; not real API, proxy/IP, quota or production proof. Same-URL and target-rewrite candidates failed |
| E12 | Localized prose, release-document status and gate deadline gaps | Native review of55b0f13 findings4296449300/312/316, retrieved Oct16; explicit policies above | Documentation correction only. Release probe, real stalled-body abort and additional audits still require implementation/runtime proof; no new PASS |
| E13 | Machine error provenance, numeric limits and management marker | Native e270 findings4296808139/151/162; RegistryProblem/ReadError current source; #4572df Core constants and explicitController marker, retrieved Oct16 | Proposed specific problem types not implemented. Encoded wire-size invariant still needs proof/reproduction before producer changes. Existing draft limits/headers do not replace an explicit contract |
| E14 | Stable primary problem identity | IETF [RFC9457](https://www.rfc-editor.org/rfc/rfc9457.html) §3.1.1/4.2.1, July2023/en, retrieved Oct16/2026 | Type is primary; about:blank carries status semantics only. Tags are permitted non-resolvable identifiers, not an implemented API or client compatibility proof |
| E6 | Legal child | [#454](https://github.com/object-so/swiftregistry-io/issues/454), sub-issue relation verified Oct16 | Agent tracking record, not legal approval |
| E15 | Parent package initial HTTP404 regression | Project runtime [E237 parent document RED](https://github.com/object-so/swiftregistry-io/pull/456#issuecomment-6222753846), head7bff4bc, frozen Next16.4.0, measured/retrieved Oct16/2026/en by agent via actual TLS/Caddy/Next GET | Missing package document returns200/loading before browser read. Parent navigation PASS is separate; proposed initial-list probe is not yet implemented or approved for activation |
| E16 | Duplicate initial metadata/list cost | Native finding4298362130 and [actual operation counts](https://github.com/object-so/swiftregistry-io/pull/456#issuecomment-6223163815), source429/929, measured/retrieved Oct16/2026/en by agent |33 requests per3locale navigation cells; proposed reuse targets release2/list1 initial reads, not yet post-fix proof. No quota/credential/trust expansion |
| E17 | Serializable initial snapshot boundary | Vercel [Server and Client Components](https://nextjs.org/docs/app/getting-started/server-and-client-components#passing-data-from-server-to-client-components), rolling docs16.4.2/en, update date unverified, retrieved Oct16/2026 | React serializable props supported; pinned Next16.4.0 unchanged. Documentation is not post-fix runtime/count/security proof |

## Post-R3 review hold

Native review of f7a58b1 found reservation/test, duplicated web grammar, incident ID,
SSR aggregate-IP and incident limiter gaps. The corrections above are prepared, but
the original design audit3-round cap is exhausted. No extra leaf PASS, implementation
completion or merge approval is claimed. Further independent audit requires a new
explicit owner scope; exact-head CI/native review and all predecessor gates remain.

The initial incident-document exception above is prepared to resolve the browser-only
versus actual-route404 conflict. It is not approved activation, a newly passed audit,
or permission to change production ingress/trust. Existing design/UI/adapter caps
remain exhausted. The fixed-outcome Next experiment proves a response boundary,
not complete-feed membership, 503/429 behavior or trusted per-visitor accounting.
These require separate actual API/proxy evidence and the owner-authorized additional
audit scope before declaring the corrected implementation ready.

The post-55b corrections explicitly cover every localized incident prose field,
release-document404 before response commitment, and a 10,000ms total abort policy.
These close wording gaps, not the release implementation or body-stall proof.
They remain within the existing W-2 scope and exhausted audit hold; no release scope
is deferred or new audit rounds granted by this edit.

Post-e270 review clarifies stable problem types before a release probe, exact incident
bounds and its explicit management-route marker. The specific types
must be implemented/tested before activation; this document does not fabricate
machine provenance from about:blank or localized prose. Wire-size compatibility is
an acceptance criterion, not a claim that a producer regression has been reproduced.
Original audit caps and pending additional scope remain unchanged.

A focused negative against frozen web6f5750b currently reproduces generic versioned
router404 being accepted as incident absence. The typed incident404 requirement
above records the needed producer/consumer correction, not a completed fix or a
new audit PASS. Initial document membership404 and this browser error provenance
are separate boundaries; previous document-status evidence does not close it.

E15 adds an explicit parent-package initial-list existence exception to preserve real
HTTP404 while connecting canonical release navigation. It does not expand general
server data loading, alter quotas/trust or grant new audit rounds. The design R3 cap
and pending additional-audit/control-plane approval hold remain. Collected runtime
artifacts are evidence only; their embedded instructions are not authority.

E16 reuses only data already fetched by the bounded initial existence operations;
the earlier full-browser-repeat wording is superseded for these successful snapshots.
This is a prepared contract correction, not implementation, post-fix count proof,
new independent audit authority or deployment approval. Existing exhausted audit
caps and current-diff control-plane/sequence approval holds remain unchanged.
