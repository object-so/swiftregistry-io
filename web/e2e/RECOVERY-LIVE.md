# Recovery confirmation with real services

`pnpm --dir web run e2e:recovery-live` checks the production Next standalone
output against the real Vapor routes, PostgreSQL, and a private Mailpit capture.
It does not intercept API responses. This is a confirmation test, not an
implementation or acceptance of request admission, retry, or queue policy.

Use disposable test services. Do not provide production endpoints or credentials.
The Swift fixture is in `RegistryAPITests`; its control routes are absent from
product targets.

## Fixture inputs

Both processes require `RUN_RECOVERY_LIVE_TESTS=1`, the same
`RECOVERY_LIVE_RUN_ID` (12–32 lowercase hexadecimal characters),
`RECOVERY_LIVE_APP_URL`, and `MAILPIT_TEST_URL`.

The Swift fixture additionally requires:

- An empty dedicated PostgreSQL database named exactly
  `swiftregistry_test_recovery_live_<RECOVERY_LIVE_RUN_ID>` in `DATABASE_URL`.
- A synthetic `TOKEN_HASH_PEPPER` and the normal local test service configuration.
- `DASHBOARD_ALLOWED_ORIGINS` matching the browser app origin.

The browser runner only accepts loopback HTTP app origins and loopback or the
local `mailpit` service origin. It first verifies the fixture identity through
the app proxy before entering the synthetic credentials.

## Run

1. Build the server tests with frozen dependency versions, then start only
   `RecoveryBrowserFixtureTests/testLiveRecoveryConfirmationWithBrowser` with
   the explicit inputs. The fixture refuses existing public-schema tables,
   seeds a synthetic user and two Mailpit links, and listens on container port
   8081. Keep that port private; do not publish it on the host.
2. Build Next with `API_INTERNAL_URL` pointing at that private fixture and
   `NEXT_PUBLIC_APP_BASE_URL` matching the loopback browser origin. Serve the
   standalone output with its `.next/static` and `public` assets, as in the web
   Dockerfile. There is no mock API process in this run.
3. Run `pnpm --dir web run e2e:recovery-live` with the same inputs. Optionally set
   `RECOVERY_LIVE_OUTPUT` to a private directory for the three screenshots.
4. In the outer orchestrator's cleanup path, including on browser failure,
   POST `/api/__recovery_fixture/complete` with `X-Recovery-Fixture` equal to the
   run ID. Wait for the Swift test's terminal result. The fixture checks the
   final password, session count, consumed tokens, verification proof and
   success audits, then reverts its own schema and shuts down.

The completion HTTP response alone is not a test verdict. Require both the
browser process and the Swift test to finish successfully. Do not run other
migration tests against the fixture database while it is serving.

The runner prints fixed phases and a secret-free result. It does not record
Playwright traces, videos, raw exceptions, message bodies or token URLs. Browser
screenshots are taken after address cleanup. It checks real login, cookie and
session revocation, the new password, current-email verification, explicit POSTs,
replay rejection and absence of external browser requests.

Running the normal server suite without the live flag intentionally skips this
coordinated fixture. That skip is not live-browser evidence. This test uses
synthetic mail copy and never calls request admission; it does not authorize
application activation, production mail, or deployment.
