import Foundation
import Testing
@testable import RegistryCore

struct AccountEmailVerificationTests {
    @Test("email verification records bind a user to the verified email and timestamp")
    func record() throws {
        let id = UUID(), date = Date(timeIntervalSince1970: 1_800_000_000)
        let record = try AccountEmailVerification(userID: id, email: "fixture@example.com", verifiedAt: date)
        #expect(record.$user.id == id)
        #expect(record.email == "fixture@example.com")
        #expect(record.verifiedAt == date)
    }

    @Test("verification records reject noncanonical identity and nonfinite timestamps")
    func validation() {
        for email in ["", "Fixture@example.com", "fixture@example.com\r\nBcc: other@example.com"] {
            #expect(throws: AccountEmailVerificationError.self) {
                try AccountEmailVerification(userID: UUID(), email: email, verifiedAt: Date())
            }
        }
        #expect(throws: AccountEmailVerificationError.self) {
            try AccountEmailVerification(userID: UUID(), email: "fixture@example.com", verifiedAt: Date(timeIntervalSince1970: .infinity))
        }
    }

    @Test("verification schema is part of the canonical migration lifecycle")
    func migrationRegistered() {
        #expect(RegistryPersistence.migrations().contains { $0 is CreateAccountEmailVerification })
    }
}
