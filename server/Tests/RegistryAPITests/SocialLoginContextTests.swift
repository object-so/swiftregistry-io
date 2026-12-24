import Foundation
import Testing
@testable import RegistryAPI
@testable import RegistryCore

struct SocialLoginContextTests {
    let origin = "https://console.fixture.invalid"
    let revision = String(repeating: "a", count: 64)
    let verifier = String(repeating: "v", count: 43)
    let nonce = String(repeating: "n", count: 43)

    @Test
    func encryptedContextPreservesOnlyValidatedReturnMetadata() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        let target = "/ja/invite#token=fixture_invitation"
        let encrypted = try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "ja", returnTo: target, tokens: tokens, attemptID: id, provider: .github)
        #expect(encrypted.range(of: Data(verifier.utf8)) == nil)
        #expect(encrypted.range(of: Data(target.utf8)) == nil)
        let value = try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github)
        #expect(value.version == 1)
        #expect(value.verifier == verifier)
        #expect(value.nonce == nonce)
        #expect(value.destination == target)
    }

    @Test
    func contextCannotMoveBetweenAttemptsProvidersHostsKeysOrClientRevisions() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        let encrypted = try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "en", returnTo: nil, tokens: tokens, attemptID: id, provider: .google)
        #expect(throws: (any Error).self) { try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: tokens, attemptID: UUID(), provider: .google) }
        #expect(throws: (any Error).self) { try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github) }
        #expect(throws: (any Error).self) { try SocialLoginContext.open(encrypted, origin: "https://app.fixture.invalid", revision: revision, tokens: tokens, attemptID: id, provider: .google) }
        #expect(throws: (any Error).self) { try SocialLoginContext.open(encrypted, origin: origin, revision: String(repeating: "b", count: 64), tokens: tokens, attemptID: id, provider: .google) }
        #expect(throws: (any Error).self) { try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: TokenHasher(pepper: "other-key"), attemptID: id, provider: .google) }
        #expect(throws: (any Error).self) { try tokens.openSSO(encrypted, organizationID: id) }
    }

    @Test
    func tamperedUnknownVersionAndPlaintextContextsCannotDowngrade() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        let encrypted = try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "ko", returnTo: nil, tokens: tokens, attemptID: id, provider: .github)
        var tampered = encrypted
        tampered[tampered.startIndex] ^= 1
        #expect(throws: (any Error).self) { try SocialLoginContext.open(tampered, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github) }
        let unknown = SocialLoginContext(version: 2, origin: origin, revision: revision, verifier: verifier, nonce: nonce, locale: "ko", returnTo: nil)
        let future = try tokens.sealSocialLogin(JSONEncoder().encode(unknown), attemptID: id, provider: .github)
        #expect(throws: (any Error).self) { try SocialLoginContext.open(future, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github) }
        #expect(throws: (any Error).self) { try SocialLoginContext.open(Data(verifier.utf8), origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github) }
        #expect(throws: (any Error).self) { try SocialLoginContext.open(Data(repeating: 0, count: 4097), origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github) }
    }

    @Test
    func unsafeReturnOriginsAndLocalesAreRejectedBeforeEncryption() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        for target in ["https://attacker.invalid", "//attacker.invalid", "/en/invite#token=fixture", "/ko/dashboard#token=fixture", "/ko/invite#token=fixture&other=1"] {
            #expect(throws: (any Error).self) { try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
                locale: "ko", returnTo: target, tokens: tokens, attemptID: id, provider: .github) }
        }
        for invalid in ["http://console.fixture.invalid", "https://user:secret@console.fixture.invalid", origin + "/path", origin + "?q=1", origin + "#fragment"] {
            #expect(throws: (any Error).self) { try SocialLoginContext.seal(origin: invalid, revision: revision, verifier: verifier, nonce: nonce,
                locale: "ko", returnTo: nil, tokens: tokens, attemptID: id, provider: .github) }
        }
        #expect(throws: (any Error).self) { try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "xx", returnTo: nil, tokens: tokens, attemptID: id, provider: .github) }
        #expect(throws: (any Error).self) { try SocialLoginContext.seal(origin: origin, revision: revision, verifier: "short", nonce: nonce,
            locale: "ko", returnTo: nil, tokens: tokens, attemptID: id, provider: .github) }
    }
}
