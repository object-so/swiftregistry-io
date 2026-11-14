import Foundation
import XCTest
@testable import RegistryAPI
@testable import RegistryCore

final class SocialLoginContextTests: XCTestCase {
    let origin = "https://console.fixture.invalid"
    let revision = String(repeating: "a", count: 64)
    let verifier = String(repeating: "v", count: 43)
    let nonce = String(repeating: "n", count: 43)

    func testEncryptedContextPreservesOnlyValidatedReturnMetadata() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        let target = "/ja/invite#token=fixture_invitation"
        let encrypted = try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "ja", returnTo: target, tokens: tokens, attemptID: id, provider: .github)
        XCTAssertNil(encrypted.range(of: Data(verifier.utf8)))
        XCTAssertNil(encrypted.range(of: Data(target.utf8)))
        let value = try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github)
        XCTAssertEqual(value.version, 1)
        XCTAssertEqual(value.verifier, verifier)
        XCTAssertEqual(value.nonce, nonce)
        XCTAssertEqual(value.destination, target)
    }

    func testContextCannotMoveBetweenAttemptsProvidersHostsKeysOrClientRevisions() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        let encrypted = try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "en", returnTo: nil, tokens: tokens, attemptID: id, provider: .google)
        XCTAssertThrowsError(try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: tokens, attemptID: UUID(), provider: .google))
        XCTAssertThrowsError(try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github))
        XCTAssertThrowsError(try SocialLoginContext.open(encrypted, origin: "https://app.fixture.invalid", revision: revision, tokens: tokens, attemptID: id, provider: .google))
        XCTAssertThrowsError(try SocialLoginContext.open(encrypted, origin: origin, revision: String(repeating: "b", count: 64), tokens: tokens, attemptID: id, provider: .google))
        XCTAssertThrowsError(try SocialLoginContext.open(encrypted, origin: origin, revision: revision, tokens: TokenHasher(pepper: "other-key"), attemptID: id, provider: .google))
        XCTAssertThrowsError(try tokens.openSSO(encrypted, organizationID: id))
    }

    func testTamperedUnknownVersionAndPlaintextContextsCannotDowngrade() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        let encrypted = try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "ko", returnTo: nil, tokens: tokens, attemptID: id, provider: .github)
        var tampered = encrypted
        tampered[tampered.startIndex] ^= 1
        XCTAssertThrowsError(try SocialLoginContext.open(tampered, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github))
        let unknown = SocialLoginContext(version: 2, origin: origin, revision: revision, verifier: verifier, nonce: nonce, locale: "ko", returnTo: nil)
        let future = try tokens.sealSocialLogin(JSONEncoder().encode(unknown), attemptID: id, provider: .github)
        XCTAssertThrowsError(try SocialLoginContext.open(future, origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github))
        XCTAssertThrowsError(try SocialLoginContext.open(Data(verifier.utf8), origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github))
        XCTAssertThrowsError(try SocialLoginContext.open(Data(repeating: 0, count: 4097), origin: origin, revision: revision, tokens: tokens, attemptID: id, provider: .github))
    }

    func testUnsafeReturnOriginsAndLocalesAreRejectedBeforeEncryption() throws {
        let tokens = try TokenHasher(pepper: "social-context-fixture"), id = UUID()
        for target in ["https://attacker.invalid", "//attacker.invalid", "/en/invite#token=fixture", "/ko/dashboard#token=fixture", "/ko/invite#token=fixture&other=1"] {
            XCTAssertThrowsError(try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
                locale: "ko", returnTo: target, tokens: tokens, attemptID: id, provider: .github))
        }
        for invalid in ["http://console.fixture.invalid", "https://user:secret@console.fixture.invalid", origin + "/path", origin + "?q=1", origin + "#fragment"] {
            XCTAssertThrowsError(try SocialLoginContext.seal(origin: invalid, revision: revision, verifier: verifier, nonce: nonce,
                locale: "ko", returnTo: nil, tokens: tokens, attemptID: id, provider: .github))
        }
        XCTAssertThrowsError(try SocialLoginContext.seal(origin: origin, revision: revision, verifier: verifier, nonce: nonce,
            locale: "xx", returnTo: nil, tokens: tokens, attemptID: id, provider: .github))
        XCTAssertThrowsError(try SocialLoginContext.seal(origin: origin, revision: revision, verifier: "short", nonce: nonce,
            locale: "ko", returnTo: nil, tokens: tokens, attemptID: id, provider: .github))
    }
}
