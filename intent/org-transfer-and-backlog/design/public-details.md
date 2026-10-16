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
client and local OpenAPI metadata/manifest contracts. Validate locale and decoded
identity/version segments before requests; reject controls/separators and invalid
grammar using canonical repository rules and contract tests.

Only the configured registry origin supplies reads. Do not forward dashboard
cookies/tokens/headers, accept input origins or fetch URLs returned by metadata.
Use protocol media type/version, no-store, bounded responses matching existing
server limits, runtime shape validation and refusal of cross-origin redirects.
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

Keep incident domain/chronology validation in RegistryCore. RegistryAPI loads a
repository-owned public incident resource into an immutable validated snapshot and
serves `GET /api/status/incidents` plus `GET /api/status/incidents/{id}`. Document
these public, read-only management OpenAPI paths; they are not SE-0292 routes. Web
status/detail share a typed API adapter and perform response-shape checks, not domain
persistence. The feed is curated verified history, not telemetry, a live probe,
third-party subscription or new write API. Initial production resource is empty;
synthetic incidents belong only in test fixtures. Status and incident routes are
force-dynamic and use runtime no-store reads through configured API_INTERNAL_URL;
next build must not contact the runtime-only api hostname. Verify a production web
build with API unavailable, then real runtime status/detail reads.
An empty feed does not prove no
incidents occurred or all services are healthy; keep monitoring-pending messaging.

Schema: unique URL-safe id; ko/en/ja title/text; severity enum; nonempty allowlisted
affected components; startedAt; optional resolvedAt; ordered timestamp/status/text
updates; optional rootCause/prevention. Require explicit RFC3339 instants, resolution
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
  those API routes. Do not block /api/status or /api/status/* broadly: api.status is
  a valid SwiftPM identity and its listing/version/manifest paths must remain routed.
  Test registry-host denial and app/public success alongside valid api.status read
  paths. Caddy changes require direct-chat approval and existing deployment gates;
  source-route registration alone does not satisfy this isolation requirement.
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
   generated drift. Frozen web install --ignore-scripts → lint → test → build, relevant Playwright E2E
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
| E6 | Legal child | [#454](https://github.com/object-so/swiftregistry-io/issues/454), sub-issue relation verified Oct16 | Agent tracking record, not legal approval |
