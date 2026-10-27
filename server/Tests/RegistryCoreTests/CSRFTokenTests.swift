import Testing
@testable import RegistryCore

struct CSRFTokenTests {
    @Test func signedTokenIsBoundToSessionAndNonce() throws {
        let hasher = try TokenHasher(pepper: "fixture-pepper")
        let nonce = "fixture-nonce-012345678901234567890123456789"
        let token = hasher.csrfToken(sessionToken: "session-a", nonce: nonce)
        let other = try TokenHasher(pepper: "other-pepper")
        #expect(hasher.verifiesCSRFToken(token, sessionToken: "session-a"))
        #expect(!hasher.verifiesCSRFToken(token, sessionToken: "session-b"))
        #expect(!hasher.verifiesCSRFToken(token + "0", sessionToken: "session-a"))
        #expect(!hasher.verifiesCSRFToken(token.replacingOccurrences(of: "fixture", with: "changed"), sessionToken: "session-a"))
        #expect(!other.verifiesCSRFToken(token, sessionToken: "session-a"))
        for malformed in ["", ".", "x.y.z", "x." + String(repeating: "a", count: 64)] {
            #expect(!hasher.verifiesCSRFToken(malformed, sessionToken: "session-a"))
        }
    }
}
