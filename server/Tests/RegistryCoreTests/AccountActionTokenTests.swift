import Foundation
import Testing
@testable import RegistryCore

struct AccountActionTokenTests {
    private let issued = Date(timeIntervalSince1970: 1_800_000_000)
    private let digest = String(repeating: "a", count: 64)

    @Test("account action migration is registered in the canonical lifecycle")
    func migrationRegistered() {
        #expect(RegistryPersistence.migrations().contains { $0 is CreateAccountActionToken })
    }

    @Test("account action tokens bind user, purpose, target email and hash without plaintext")
    func validRecord() throws {
        let userID = UUID()
        let token = try AccountActionToken(userID: userID, purpose: .passwordReset,
                                           tokenHash: digest, targetEmail: "fixture@example.com",
                                           issuedAt: issued, expiresAt: issued.addingTimeInterval(3600))
        #expect(token.$user.id == userID)
        #expect(token.purpose == .passwordReset)
        #expect(token.tokenHash == digest)
        #expect(token.targetEmail == "fixture@example.com")
        #expect(token.consumedAt == nil)
    }

    @Test("lifetime limits are enforced at purpose-specific boundaries")
    func lifetimeBounds() throws {
        for purpose in AccountActionPurpose.allCases {
            #expect(throws: Never.self) {
                try AccountActionToken(userID: UUID(), purpose: purpose, tokenHash: digest,
                                       targetEmail: "fixture@example.com", issuedAt: issued,
                                       expiresAt: issued.addingTimeInterval(purpose.maximumLifetime))
            }
            for duration in [-1.0, 0, purpose.maximumLifetime + 1] {
                #expect(throws: AccountActionTokenError.self) {
                    try AccountActionToken(userID: UUID(), purpose: purpose, tokenHash: digest,
                                           targetEmail: "fixture@example.com", issuedAt: issued,
                                           expiresAt: issued.addingTimeInterval(duration))
                }
            }
        }
        #expect(AccountActionPurpose.passwordReset.maximumLifetime == 3600)
        #expect(AccountActionPurpose.emailVerification.maximumLifetime == 86400)
    }

    @Test("plaintext and malformed token digests are rejected without echoing them")
    func malformedDigest() {
        for value in ["synthetic-plaintext-fixture", String(repeating: "A", count: 64), "abc", ""] {
            #expect(throws: AccountActionTokenError.self) {
                try AccountActionToken(userID: UUID(), purpose: .passwordReset, tokenHash: value,
                                       targetEmail: "fixture@example.com", issuedAt: issued,
                                       expiresAt: issued.addingTimeInterval(60))
            }
        }
    }

    @Test("target identity must be canonical and cannot inject a mail header")
    func canonicalTarget() {
        for email in ["", " Fixture@example.com", "Fixture@example.com", "fixture@example.com\r\nBcc: other@example.com"] {
            #expect(throws: AccountActionTokenError.self) {
                try AccountActionToken(userID: UUID(), purpose: .emailVerification, tokenHash: digest,
                                       targetEmail: email, issuedAt: issued,
                                       expiresAt: issued.addingTimeInterval(60))
            }
        }
    }

    @Test("non-finite timestamps cannot bypass expiration limits")
    func finiteTimes() {
        for instant in [Date(timeIntervalSince1970: .infinity), Date(timeIntervalSince1970: -.infinity)] {
            #expect(throws: AccountActionTokenError.self) {
                try AccountActionToken(userID: UUID(), purpose: .passwordReset, tokenHash: digest,
                                       targetEmail: "fixture@example.com", issuedAt: instant, expiresAt: instant)
            }
        }
    }
}
