import Testing
import Crypto
import _CryptoExtras
import Foundation
@testable import RegistryCore

struct GoogleIdentityTests {
    let fixture = OIDCIdentityTests()
    func jwk(_ key: _RSA.Signing.PrivateKey) throws -> OIDCJWK {
        let values = try key.publicKey.getKeyPrimitives()
        return OIDCJWK(kty: "RSA", kid: "test-key", alg: "RS256",
                       n: OIDCIdentity.base64(values.modulus), e: OIDCIdentity.base64(values.publicExponent))
    }
    func token(_ values: [String: Any], key: _RSA.Signing.PrivateKey, alg: String = "RS256") throws -> String {
        let input = try fixture.message(fixture.claims(values), alg: alg)
        let signature = try key.signature(for: SHA256.hash(data: Data(input.utf8)), padding: .insecurePKCS1v1_5)
        return input + "." + OIDCIdentity.base64(signature.rawRepresentation)
    }
    func verify(_ token: String, keys: [OIDCJWK], clientID: String = "registry", nonce: String = "nonce") throws -> (email: String, sub: String) {
        try GoogleIdentity.verify(token, keys: keys, clientID: clientID, nonce: nonce, now: fixture.now)
    }

    @Test func acceptsDocumentedIssuersAndPreservesSubjectAcrossEmailChanges() throws {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048), publicKey = try jwk(key)
        for issuer in [GoogleIdentity.issuer, "accounts.google.com"] {
            for email in ["member@gmail.com", "changed@example.com"] {
                let signed = try token(["iss": issuer, "sub": "Stable-Subject_1", "email": email], key: key)
                let identity = try verify(signed, keys: [publicKey])
                #expect(identity.sub == "Stable-Subject_1")
                #expect(identity.email == email)
            }
        }
        #expect(GoogleIdentity.issuer == "https://accounts.google.com")
    }

    @Test func rejectsInvalidIdentityBindingsAndSubjects() throws {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048), publicKey = try jwk(key)
        let rejected: [[String: Any]] = [
            ["iss": "https://attacker.example.com"], ["aud": "other"], ["nonce": "other"],
            ["exp": fixture.now.timeIntervalSince1970], ["email_verified": false],
            ["email_verified": "true"], ["sub": "한글"], ["sub": "control\u{0}subject"],
        ]
        for invalid in rejected {
            var values: [String: Any] = ["iss": GoogleIdentity.issuer]
            values.merge(invalid) { _, new in new }
            let signed = try token(values, key: key)
            #expect(throws: (any Error).self) { try verify(signed, keys: [publicKey]) }
        }
    }

    @Test func doesNotRemoveOrganizationDomainPolicy() throws {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048), publicKey = try jwk(key)
        let signed = try token(["iss": GoogleIdentity.issuer, "email": "member@gmail.com"], key: key)
        #expect(try verify(signed, keys: [publicKey]).email == "member@gmail.com")
        #expect(throws: (any Error).self) {
            try OIDCIdentity.verify(signed, keys: [publicKey], issuer: GoogleIdentity.issuer, clientID: "registry",
                                    nonce: "nonce", allowedDomains: ["enterprise.example.com"], now: fixture.now)
        }
    }

    @Test func rejectsUnsupportedAlgorithmsDuplicateKeysAndEmptyConfiguration() throws {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048), publicKey = try jwk(key)
        let signed = try token(["iss": GoogleIdentity.issuer], key: key)
        #expect(throws: (any Error).self) { try verify(signed, keys: [publicKey, publicKey]) }
        #expect(throws: (any Error).self) { try verify(signed, keys: [publicKey], clientID: "") }
        #expect(throws: (any Error).self) { try verify(signed, keys: [publicKey], nonce: "") }
        let unsupported = try token(["iss": GoogleIdentity.issuer], key: key, alg: "HS256")
        #expect(throws: (any Error).self) { try verify(unsupported, keys: [publicKey]) }
    }
}
