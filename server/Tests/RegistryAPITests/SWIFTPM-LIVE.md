# Real SwiftPM publish test

`SwiftPMPublishLiveTests/testRealSwiftPMPublishesPrivatePackage` runs the installed
`swift package-registry login` and `publish` against a real loopback HTTPS Vapor server,
PostgreSQL, and a real disposable MinIO/S3 artifact store. A fresh consumer
resolves the private registry dependency, records a registry pin, and builds/runs
code from the downloaded library. It also checks persistence and private read
authorization. It does not prove browser token issuance or production readiness.

Run only in a disposable credential-free Linux Swift container with `zip`, `unzip`, and
the repository's frozen Swift dependencies. The regular test suite intentionally
skips this test. Set these inputs explicitly:

- `RUN_SWIFTPM_LIVE_TESTS=1`.
- `SWIFTPM_LIVE_RUN_ID`: exactly 16 lowercase hexadecimal characters.
- `DATABASE_URL`: an empty dedicated PostgreSQL database named exactly
  `swiftregistry_test_swiftpm_live_<SWIFTPM_LIVE_RUN_ID>`.
- A synthetic `TOKEN_HASH_PEPPER` and the normal isolated test configuration.
- `RUN_S3_INTEGRATION_TESTS=1` and `S3_*` inputs for an owned, disposable
  MinIO/S3 endpoint and existing test bucket. Never supply production storage.
- `SWIFTPM_LIVE_TLS_CERT` and `SWIFTPM_LIVE_TLS_KEY`: a PEM server certificate
  with an IP SAN for `127.0.0.1`, and its PEM private key.

Trust the test certificate only inside the disposable container. Do not change
host or production trust stores or disable certificate verification. SwiftPM 6.1
requires HTTPS when registry authentication is configured, including when
`--allow-insecure-http` is supplied.

Run `swift test --force-resolved-versions --filter SwiftPMPublishLiveTests` after
building the repository snapshot. The fixture binds an ephemeral loopback port;
do not publish any container port. Its credentials and SwiftPM configuration are
outside the package source tree, in an owned private temporary directory. It
does not change `HOME`, use real credentials, or create a Git checkout.
The login command reads the synthetic token from a private `--token-file`,
which the test removes before publication. SwiftPM writes the isolated netrc.

Only the known synthetic `fixture.mypackage` has `signing.onUnsigned=warn` in
its temporary consumer configuration. TLS verification, signature validation,
and checksum TOFU remain enabled. The fixture is unsigned; it does not prove
signed-package verification. The fresh cache and executable precondition verify
that downloaded library code resolves, compiles, and returns the expected value.

The fixture refuses pre-existing public-schema tables. After the test, it deletes
its own granular-permission token before reverting migrations, whose historical
constraints only accept legacy permissions. It then shuts down the server and
removes its temporary package/configuration. Fluent may retain its empty migration
metadata table; this is not a completely empty database suitable for another run.
Use another fresh owned database for a new run, and retain failed fixtures for
inspection rather than clearing an unknown database. Published objects remain
in the owned test bucket for inspection; this test never clears a bucket.


## GitHub OIDC fixture

Manually dispatch `minio-artifact.yml` on `feature/602-trusted-publisher-claims` with both publication and package inspection disabled. The `trusted-oidc-fixture` job uses an existing X64 runner in the organization Default group. It provisions disposable PostgreSQL and MinIO services.

The job builds the test binary before requesting a token. Only the test process receives access to GitHub's OIDC request endpoint. The fixture derives the expected repository and workflow identity from GitHub job metadata, creates an isolated registration, and verifies wrong-audience rejection, exchange, replay rejection, and native SwiftPM login and publishing. It also verifies that the credential cannot publish a different version or read the private release. The job does not print either token or pass the GitHub token request environment to SwiftPM.
