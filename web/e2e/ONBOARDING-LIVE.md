# Browser-issued token through real SwiftPM

These opt-in scripts use the real server product target (debug build, testing
environment), production Next
standalone output, PostgreSQL, MinIO, and a private TLS reverse proxy. There is no
mock API response or injected authentication service. The browser creates an
organization, prepares a public package identity, and explicitly selects its
`publish` capability for a `package:read`/`package:publish` token; SwiftPM uses
that token to publish, resolve, and build/run a fresh registry consumer. The
browser then reloads and verifies the real package list without retaining the
token in the address, DOM, cookies, or browser storage.

Use only disposable credential-free Linux containers and synthetic service
credentials. Do not publish fixture ports, mount a Docker socket or host
credentials, change host trust, or use production databases/buckets. Build the
server snapshot with frozen dependencies before running the fixture.

1. Create a fresh empty owned PostgreSQL database named
   `swiftregistry_test_onboarding_live_<run-id>`; verify it is empty before use.
   The run ID is exactly 16 lowercase hexadecimal characters.
2. Provide an existing owned MinIO bucket and the usual synthetic `DATABASE_URL`,
   `TOKEN_HASH_PEPPER`, and `S3_*` configuration, with
   `RUN_S3_INTEGRATION_TESTS=1`. The fixture only permits local/test service names.
3. In the Swift container, the verified binary is
   `/work/.build/debug/swiftregistry`. Set `RUN_ONBOARDING_LIVE_TESTS=1`,
   `ONBOARDING_LIVE_RUN_ID`, `HTTP_HOST=0.0.0.0`, `HTTP_PORT=8081`,
   `DASHBOARD_ALLOWED_ORIGINS=http://127.0.0.1:3100`, and
   `REGISTRY_BASE_URL=https://swiftregistry-onboarding-proxy:8443`.
4. On an internal fixture network, alias the Swift container as
   `onboarding-fixture`. Provide the private registry proxy on the registry URL
   above, with a trusted test certificate for that DNS name, forwarding to the
   actual API on port 8081. Trust its certificate only in the disposable Swift
   container; keep TLS verification enabled.
5. Run `python3 onboarding-fixture.py` in that container. It migrates the dedicated
   database, starts the real API, and exposes an internal control service on 8082.
   It waits for one browser token, invokes real SwiftPM, and waits for completion.
6. Build Next with `API_INTERNAL_URL=http://onboarding-fixture:8081` and app URL
   `http://127.0.0.1:3100`. Serve its standalone output with static/public assets.
   In the browser container, use the same flag/run ID plus
   `ONBOARDING_LIVE_APP_URL=http://127.0.0.1:3100` and
   `ONBOARDING_LIVE_CONTROL_URL=http://onboarding-fixture:8082`. Run
   `pnpm --dir web run e2e:onboarding-live`. Optional inputs select only the
   supported `ONBOARDING_LIVE_LOCALE=ko|en|ja` (default `en`) and
   `ONBOARDING_LIVE_MODE=desktop-dark|mobile-light` (default `desktop-dark`).
   The viewports are 1280×900 and 390×844 respectively. Use a fresh database/run
   ID and private output directory for each of the six combinations.

The browser checks that preparation preserves the typed token name, never selects
a package automatically, and requires an explicit publish permission before issuance.

The browser arranges a synthetic account through the actual signup API, then
uses the real login and onboarding UI. No real account or mail service is used.
The token is handed over only on the internal fixture network and written into
a private temporary netrc outside the package source tree. Diagnostics are
suppressed, and this standalone runner creates no traces, videos, or error
snapshots. Welcome/scope/organization screenshots precede token creation; the
published-package screenshot follows reload and secret-retention checks. Each
capture checks the selected theme and absence of document-level horizontal overflow.

Only the known unsigned synthetic package has temporary `onUnsigned=warn`;
TLS, signature validation and checksum TOFU remain enabled. This does not prove
signed packages, every possible theme/viewport combination, pixel parity, production HTTPS topology,
or product copy approval.

The outer orchestrator must POST `/complete` to the internal control service with
`X-Onboarding-Fixture: <run-id>` even if browser startup fails, then require both
browser and fixture processes to exit successfully. Stop the owned proxy and
Next server afterward. The fixture removes its private client directory and
stops its API process. It deliberately preserves the owned database and bucket
objects for inspection; it never clears a database/bucket. Do not reuse those
records as a fresh fixture. `HOME` and shell configuration are never changed.
