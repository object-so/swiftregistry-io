import Crypto
import _CryptoExtras
import Foundation
import Testing
@testable import RegistryCore

struct GitHubTrustedPublishingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let workflow = "example/publisher/.github/workflows/release.yml@refs/heads/main"
    private let sharedWorkflow = "example/workflows/.github/workflows/release.yml@refs/tags/v1"
    private let revision = String(repeating: "a", count: 40)

    private func registration(reusable: Bool = false, event: String = "push",
                              subject: String = "repo:example/publisher:environment:Release") -> GitHubTrustedPublishing {
        GitHubTrustedPublishing(audience: "swiftregistry-issuer", subject: subject,
            repositoryID: "123", repositoryOwnerID: "456", workflowRef: workflow, ref: "refs/heads/main", refType: "branch",
            event: event, environment: "Release", runnerEnvironment: "self-hosted",
            reusableWorkflow: reusable ? .init(reference: sharedWorkflow, revision: revision) : nil)
    }

    private func claims(_ changed: [String: any Sendable] = [:]) -> [String: any Sendable] {
        let time = now.timeIntervalSince1970
        var claims: [String: any Sendable] = [
            "iss": GitHubTrustedPublishing.issuer, "aud": "swiftregistry-issuer", "sub": "repo:example/publisher:environment:Release",
            "repository_id": "123", "repository_owner_id": "456", "workflow_ref": workflow, "ref": "refs/heads/main",
            "ref_type": "branch", "event_name": "push", "environment": "Release", "runner_environment": "self-hosted",
            "jti": "synthetic-token-id", "iat": time - 10, "nbf": time - 10, "exp": time + 120,
        ]
        claims.merge(changed) { _, value in value }
        return claims
    }

    private struct Signer {
        let key = try! _RSA.Signing.PrivateKey(keySize: .bits2048)

        func jwk() throws -> OIDCJWK {
            let publicKey = try key.publicKey.getKeyPrimitives()
            return OIDCJWK(kty: "RSA", kid: "fixture", alg: "RS256", use: "sig", key_ops: ["verify"],
                n: OIDCIdentity.base64(publicKey.modulus), e: OIDCIdentity.base64(publicKey.publicExponent))
        }

        func token(_ claims: [String: any Sendable]) throws -> String {
            let header = OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "fixture"]))
            let payload = OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: claims))
            let input = header + "." + payload
            let signature = try key.signature(for: SHA256.hash(data: Data(input.utf8)), padding: .insecurePKCS1v1_5)
            return input + "." + OIDCIdentity.base64(signature.rawRepresentation)
        }
    }

    @Test func exactRegisteredWorkflowProducesReplayIdentity() throws {
        let signer = Signer()
        let policy = registration()
        let token = try signer.token(claims())
        let verified = try policy.verify(token, keys: [signer.jwk()], now: now, oldestIssuedAt: now.addingTimeInterval(-60))
        #expect(verified.tokenID == "synthetic-token-id")
        #expect(verified.expiresAt == now.addingTimeInterval(120))
        #expect(throws: (any Error).self) {
            try policy.verify(token, keys: [Signer().jwk()], now: now, oldestIssuedAt: now.addingTimeInterval(-60))
        }
    }

    @Test func immutableSubjectRequiresTheExactRegisteredOwnerAndRepository() throws {
        let signer = Signer()
        let keys = try [signer.jwk()]
        let subject = "repo:example@456/publisher@123:environment:Release"
        let policy = registration(subject: subject)
        let oldest = now.addingTimeInterval(-60)
        let immutable = try signer.token(claims(["sub": subject]))
        #expect(try policy.verify(immutable, keys: keys, now: now, oldestIssuedAt: oldest).tokenID == "synthetic-token-id")

        for otherSubject in ["repo:example/publisher:environment:Release", "repo:example@456/publisher@999:environment:Release"] {
            let token = try signer.token(claims(["sub": otherSubject]))
            #expect(throws: OIDCFailure.self) {
                try policy.verify(token, keys: keys, now: now, oldestIssuedAt: oldest)
            }
        }
    }

    @Test func signedClaimsCannotWidenRegistrationOrFreshness() throws {
        let signer = Signer()
        let keys = try [signer.jwk()]
        let time = now.timeIntervalSince1970
        let cases: [[String: any Sendable]] = [
            ["iss": "https://unknown.example"], ["aud": "other-service"], ["sub": "unregistered-subject"],
            ["repository_id": "789"], ["repository_owner_id": "999"],
            ["workflow_ref": "example/publisher/.github/workflows/other.yml@refs/heads/main"],
            ["ref": "refs/heads/unregistered"], ["ref_type": "tag"], ["environment": "Other"],
            ["event_name": "pull_request_target"], ["runner_environment": "github-hosted"], ["jti": ""],
            ["iat": time - 61], ["iat": time + 1], ["nbf": time + 1], ["exp": time],
        ]
        for changed in cases {
            let token = try signer.token(claims(changed))
            #expect(throws: (any Error).self) {
                try registration().verify(token, keys: keys, now: now, oldestIssuedAt: now.addingTimeInterval(-60))
            }
        }
        let pullRequest = try signer.token(claims(["event_name": "pull_request"]))
        #expect(throws: (any Error).self) {
            try registration(event: "pull_request").verify(pullRequest, keys: keys, now: now, oldestIssuedAt: now.addingTimeInterval(-60))
        }
    }

    @Test func reusableWorkflowRequiresItsRegisteredRevision() throws {
        let signer = Signer()
        let keys = try [signer.jwk()]
        let valid = try signer.token(claims(["job_workflow_ref": sharedWorkflow, "job_workflow_sha": revision]))
        #expect(try registration(reusable: true).verify(valid, keys: keys, now: now, oldestIssuedAt: now.addingTimeInterval(-60)).tokenID == "synthetic-token-id")
        #expect(throws: (any Error).self) {
            try registration().verify(valid, keys: keys, now: now, oldestIssuedAt: now.addingTimeInterval(-60))
        }
        for changed: [String: any Sendable] in [
            ["job_workflow_ref": sharedWorkflow], ["job_workflow_ref": sharedWorkflow, "job_workflow_sha": String(repeating: "b", count: 40)],
        ] {
            let token = try signer.token(claims(changed))
            #expect(throws: (any Error).self) {
                try registration(reusable: true).verify(token, keys: keys, now: now, oldestIssuedAt: now.addingTimeInterval(-60))
            }
        }
    }
}
