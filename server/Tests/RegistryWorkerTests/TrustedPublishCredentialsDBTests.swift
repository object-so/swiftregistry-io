import Crypto
import _CryptoExtras
import Fluent
import SQLKit
import XCTVapor
@testable import RegistryCore

final class TrustedPublishCredentialsDBTests: XCTestCase {
    func testTrustedPublishCredentialCannotWidenOrSurviveRegistrationRevocation() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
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

            let hasher = try TokenHasher(pepper: "trusted-publish-credential-fixture")
            let store = TrustedPublishCredentials(database: app.db, tokens: hasher)
            let scope = try Scope("acme"), name = try PackageName("tool"), version = try SemanticVersion("1.2.3")
            let issued = try await store.issue(registration: registrationID, jwt: jwt, keys: [jwk], scope: scope, name: name, version: version, now: { now })
            XCTAssertTrue(issued.plaintext.hasPrefix(TokenHasher.trustedPublishCredentialPrefix))
            XCTAssertEqual(issued.expiresAt, now.addingTimeInterval(120))
            let live = try await store.authorize(issued.plaintext, scope: scope, name: name, version: version, now: { now })
            XCTAssertEqual(live.organizationID, owner)
            XCTAssertEqual(live.packageID, packageID)
            let hashed = try await sql.raw("SELECT token_hash FROM trusted_publish_credentials WHERE id = \(bind: live.id)").first()
            XCTAssertEqual(try hashed?.decode(column: "token_hash", as: String.self), hasher.hash(issued.plaintext))
            let generic = try await RegistryCore.Token.query(on: app.db).filter(\.$tokenHash == hasher.hash(issued.plaintext)).count()
            XCTAssertEqual(generic, 0)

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
                _ = try await store.issue(registration: registrationID, jwt: jwt, keys: [jwk], scope: scope, name: name, version: version, now: { now })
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
