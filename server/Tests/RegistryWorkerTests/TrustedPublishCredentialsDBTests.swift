import Crypto
import _CryptoExtras
import Fluent
import RegistryTestSupport
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

final class TrustedPublishCredentialsDBTests: XCTestCase {
    func testTrustedPublishCredentialCannotWidenOrSurviveRegistrationRevocation() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            let policy = GitHubTrustedPublishing(audience: "fixture-registry", subject: "repo:fixture/release:ref:refs/tags/v1.2.3",
                repositoryID: "123", repositoryOwnerID: "456", workflowRef: "fixture/release/.github/workflows/publish.yml@refs/tags/v1.2.3",
                ref: "refs/tags/v1.2.3", refType: "tag", event: "push", environment: nil, runnerEnvironment: "self-hosted")
            let registrationID = UUID()
            let packageID = try package.requireID()
            let owner = try await package.$scope.get(on: app.db).$organization.id
            let policyJSON = String(decoding: try JSONEncoder().encode(policy), as: UTF8.self)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("""
                INSERT INTO trusted_publisher_registrations (id, organization_id, package_id, policy_json)
                VALUES (\(bind: registrationID), \(bind: owner), \(bind: packageID), \(bind: policyJSON))
                """).run()
            let key = try _RSA.Signing.PrivateKey(keySize: .bits2048)
            let primitives = try key.publicKey.getKeyPrimitives()
            let jwk = OIDCJWK(kty: "RSA", kid: "fixture", alg: "RS256", n: OIDCIdentity.base64(primitives.modulus), e: OIDCIdentity.base64(primitives.publicExponent))
            let time = now.timeIntervalSince1970
            let header = OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "fixture"]))
            let claims: [String: Any] = [
                "iss": GitHubTrustedPublishing.issuer, "sub": policy.subject, "aud": policy.audience,
                "repository_id": policy.repositoryID, "repository_owner_id": policy.repositoryOwnerID,
                "workflow_ref": policy.workflowRef, "ref": policy.ref, "ref_type": policy.refType, "event_name": policy.event,
                "runner_environment": policy.runnerEnvironment, "jti": "fixture-issued-identity", "iat": time - 2, "nbf": time - 2, "exp": time + 120,
            ]
            let input = header + "." + OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: claims))
            let signature = try key.signature(for: SHA256.hash(data: Data(input.utf8)), padding: .insecurePKCS1v1_5)
            let jwt = input + "." + OIDCIdentity.base64(signature.rawRepresentation)

            var httpClaims = claims
            httpClaims["jti"] = "fixture-http-identity"
            let httpInput = header + "." + OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: httpClaims))
            let httpSignature = try key.signature(for: SHA256.hash(data: Data(httpInput.utf8)), padding: .insecurePKCS1v1_5)
            let httpJWT = httpInput + "." + OIDCIdentity.base64(httpSignature.rawRepresentation)

            let hasher = try TokenHasher(pepper: "trusted-publish-credential-fixture")
            let store = TrustedPublishCredentials(database: app.db, tokens: hasher)
            let scope = try Scope("acme"), name = try PackageName("tool"), version = try SemanticVersion("1.2.3")
            let issued = try await store.issue(registration: registrationID, jwt: jwt, scope: scope, name: name, version: version, now: { now }) { _ in [jwk] }
            XCTAssertTrue(issued.plaintext.hasPrefix(TokenHasher.trustedPublishCredentialPrefix))
            XCTAssertEqual(issued.expiresAt, now.addingTimeInterval(120))
            let live = try await store.authorize(issued.plaintext, scope: scope, name: name, version: version, now: { now })
            XCTAssertEqual(live.organizationID, owner)
            XCTAssertEqual(live.packageID, packageID)
            let hashed = try await sql.raw("SELECT token_hash FROM trusted_publish_credentials WHERE id = \(bind: live.id)").first()
            XCTAssertEqual(try hashed?.decode(column: "token_hash", as: String.self), hasher.hash(issued.plaintext))
            let generic = try await RegistryCore.Token.query(on: app.db).filter(\.$tokenHash == hasher.hash(issued.plaintext)).count()
            XCTAssertEqual(generic, 0)

            let identity = try await PublishTokenAuthenticator(db: app.db, hasher: hasher, envToken: nil, trustedPublishingEnabled: true)
                .authenticate(bearer: issued.plaintext, clientIP: nil)
            let coordinates = PublishCoordinates(scope: scope, name: name, version: version)
            let manifest = "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Fixture\", targets: [])\n"
            let bytes = ZipArchive.make(files: [("Package.swift", Array(manifest.utf8))])
            let checksum = SourceArchiveChecksum.sha256Hex(bytes)
            try await FluentPublishStore(database: app.db).publish(.init(coordinates: coordinates, identity: identity,
                checksum: checksum, byteSize: bytes.count, storageKey: PublishController.storageKey(coordinates, checksum: checksum),
                manifests: .init(defaultManifest: .init(filename: "Package.swift", content: manifest, swiftToolsVersion: nil,
                    isDefault: true), versionedManifests: []))) {}
            let release = try await sql.raw("""
                SELECT publish_authorization_kind FROM releases WHERE package_id = \(bind: packageID) AND version = '1.2.3'
                """).first()
            XCTAssertEqual(try release?.decode(column: "publish_authorization_kind", as: String.self), "trustedPublisher")

            app.tokenHasher = hasher
            let keyDocument = try JSONEncoder().encode(OIDCJWKS(keys: [jwk]))
            let keys = GitHubPublishingKeys(transport: OIDCTransport { url, form, authorization in
                XCTAssertEqual(url, GitHubTrustedPublishing.keysURL)
                XCTAssertNil(form)
                XCTAssertNil(authorization)
                return keyDocument
            })
            try app.register(collection: TrustedPublishingController(keys: keys))
            let exchangePath = "api/publish/trusted/\(registrationID)/exchange"
            let prepare: @Sendable (inout XCTHTTPRequest) throws -> Void = { request in
                request.headers.bearerAuthorization = BearerAuthorization(token: httpJWT)
                try request.content.encode(["scope": scope.value, "name": name.value, "version": version.precedenceDescription], as: .json)
            }
            try await app.test(.POST, exchangePath, beforeRequest: { try prepare(&$0) }, afterResponse: { response async throws in
                XCTAssertEqual(response.status, .ok)
                XCTAssertEqual(response.headers.first(name: .cacheControl), "no-store")
                let body = try response.content.decode([String: String].self)
                let token = try XCTUnwrap(body["token"])
                let authorization = try await store.authorize(token, scope: scope, name: name, version: version, now: { now })
                XCTAssertEqual(authorization.packageID, packageID)
            })
            try await app.test(.POST, exchangePath, beforeRequest: { try prepare(&$0) }, afterResponse: { response async in
                XCTAssertEqual(response.status, .unauthorized)
                XCTAssertFalse(response.body.string.contains(httpJWT))
            })

            let different = try SemanticVersion("1.2.4")
            do {
                _ = try await store.authorize(issued.plaintext, scope: scope, name: name, version: different, now: { now })
                XCTFail("Trusted credential allowed another version")
            } catch TrustedPublishCredentials.Failure.invalidCredential {}
            do {
                _ = try await store.authorize(issued.plaintext, scope: scope, name: PackageName("other"), version: version, now: { now })
                XCTFail("Trusted credential allowed another package")
            } catch TrustedPublishCredentials.Failure.invalidCredential {}
            do {
                _ = try await store.authorize(issued.plaintext, scope: scope, name: name, version: version, now: { issued.expiresAt })
                XCTFail("Expired trusted credential was accepted")
            } catch TrustedPublishCredentials.Failure.invalidCredential {}
            do {
                _ = try await store.issue(registration: registrationID, jwt: jwt, scope: scope, name: name, version: version, now: { now }) { _ in [jwk] }
                XCTFail("OIDC identity was used twice")
            } catch TrustedPublishingExchange.Failure.alreadyConsumed {}

            try await sql.raw("UPDATE trusted_publisher_registrations SET disabled_at = \(bind: now) WHERE id = \(bind: registrationID)").run()
            try await sql.raw("UPDATE trusted_publisher_registrations SET disabled_at = NULL WHERE id = \(bind: registrationID)").run()
            do {
                _ = try await store.authorize(issued.plaintext, scope: scope, name: name, version: version, now: { now })
                XCTFail("Re-enabling the registration revived its previous credential")
            } catch TrustedPublishCredentials.Failure.invalidCredential {}
        }
    }
}
