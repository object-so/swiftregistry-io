import Testing
import Crypto
import _CryptoExtras
import Foundation
@testable import RegistryCore

struct OIDCIdentityTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func claims(_ overrides: [String: Any] = [:]) -> [String: Any] {
        var values: [String: Any] = ["iss": "https://idp.example.com", "sub": "subject", "aud": "registry", "exp": now.timeIntervalSince1970 + 300,
                                   "iat": now.timeIntervalSince1970, "nonce": "nonce", "email": "member@example.com", "email_verified": true]
        values.merge(overrides) { _, new in new }; return values
    }
    func message(_ claims: [String: Any], alg: String) throws -> String {
        let header = try JSONSerialization.data(withJSONObject: ["alg": alg, "kid": "test-key"])
        return OIDCIdentity.base64(header) + "." + OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: claims))
    }
    func verify(_ token: String, _ key: OIDCJWK) throws -> (email: String, sub: String) {
        try OIDCIdentity.verify(token, keys: [key], issuer: "https://idp.example.com", clientID: "registry", nonce: "nonce", allowedDomains: ["example.com"], now: now)
    }
    @Test func rs256AndES256RuntimeKeys() throws {
        let rsa = try _RSA.Signing.PrivateKey(keySize: .bits2048)
        let primitives = try rsa.publicKey.getKeyPrimitives()
        let jwk = OIDCJWK(kty: "RSA", kid: "test-key", alg: "RS256", n: OIDCIdentity.base64(primitives.modulus), e: OIDCIdentity.base64(primitives.publicExponent))
        let input = try message(claims(), alg: "RS256")
        let signature = try rsa.signature(for: SHA256.hash(data: Data(input.utf8)), padding: .insecurePKCS1v1_5)
        #expect(try verify(input + "." + OIDCIdentity.base64(signature.rawRepresentation), jwk).email == "member@example.com")
        #expect(try verify(input + "." + OIDCIdentity.base64(signature.rawRepresentation), jwk).sub == "subject")
        let ec = P256.Signing.PrivateKey(), raw = ec.publicKey.x963Representation
        let ecKey = OIDCJWK(kty: "EC", kid: "test-key", alg: "ES256", crv: "P-256", x: OIDCIdentity.base64(raw.subdata(in: 1..<33)), y: OIDCIdentity.base64(raw.subdata(in: 33..<65)))
        let ecInput = try message(claims(), alg: "ES256")
        #expect(try verify(ecInput + "." + OIDCIdentity.base64(ec.signature(for: Data(ecInput.utf8)).rawRepresentation), ecKey).email == "member@example.com")
    }
    @Test func rejectsInvalidClaimsAndForgery() throws {
        let key = P256.Signing.PrivateKey(), raw = key.publicKey.x963Representation
        let jwk = OIDCJWK(kty: "EC", kid: "test-key", alg: "ES256", crv: "P-256", x: OIDCIdentity.base64(raw.subdata(in: 1..<33)), y: OIDCIdentity.base64(raw.subdata(in: 33..<65)))
        let rejected: [[String: Any]] = [
            ["aud": "someone-else"], ["iss": "https://attacker.example.com"], ["exp": now.timeIntervalSince1970],
            ["iat": now.timeIntervalSince1970 + 31], ["iat": now.timeIntervalSince1970 - 601],
            ["nonce": "other-nonce"], ["email_verified": false], ["email_verified": "true"], ["sub": String(repeating: "s", count: 256)], ["email": "member@evil.example.com"],
            ["email": "member@sub.example.com"], ["aud": ["registry", "other"]], ["azp": "other"], ["sub": ""],
        ]
        for overrides in rejected {
            let input = try message(claims(overrides), alg: "ES256")
            let token = input + "." + OIDCIdentity.base64(try key.signature(for: Data(input.utf8)).rawRepresentation)
            #expect(throws: (any Error).self) { try verify(token, jwk) }
        }
        for missing in ["email_verified", "sub"] {
            var payload = claims(); payload.removeValue(forKey: missing)
            let input = try message(payload, alg: "ES256")
            let token = input + "." + OIDCIdentity.base64(try key.signature(for: Data(input.utf8)).rawRepresentation)
            #expect(throws: (any Error).self) { try verify(token, jwk) }
        }
        for subject in ["s", String(repeating: "s", count: 255)] {
            let input = try message(claims(["sub": subject]), alg: "ES256")
            let token = input + "." + OIDCIdentity.base64(try key.signature(for: Data(input.utf8)).rawRepresentation)
            #expect(try verify(token, jwk).sub == subject)
        }
        let input = try message(claims(), alg: "ES256")
        let forged = input + "." + OIDCIdentity.base64(try P256.Signing.PrivateKey().signature(for: Data(input.utf8)).rawRepresentation)
        #expect(throws: (any Error).self) { try verify(forged, jwk) }
        let valid = input + "." + OIDCIdentity.base64(try key.signature(for: Data(input.utf8)).rawRepresentation)
        #expect(throws: (any Error).self) { try OIDCIdentity.verify(valid, keys: [jwk, jwk], issuer: "https://idp.example.com", clientID: "registry", nonce: "nonce", allowedDomains: ["example.com"], now: now) }
    }
    @Test func pkceAndSecretSeparation() throws {
        #expect(OIDCIdentity.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let tokens = try TokenHasher(pepper: "fixture"), org = UUID(), plaintext = Data("secret".utf8)
        let ciphertext = try tokens.sealSSO(plaintext, organizationID: org)
        #expect(ciphertext != plaintext)
        #expect(try tokens.openSSO(ciphertext, organizationID: org) == plaintext)
        #expect(throws: (any Error).self) { try tokens.openSSO(ciphertext, organizationID: UUID()) }
        #expect(throws: (any Error).self) { try tokens.openWebhook(ciphertext, webhookID: org) }
        for url in ["http://idp.example.com", "https://user:password@idp.example.com", "https://idp.example.com/#fragment"] {
            #expect(throws: (any Error).self) { try OIDCIdentity.httpsURL(url) }
        }
    }
}
