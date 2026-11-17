import Foundation
import RegistryCore
import Testing

@Test func operatorAccountStartsPendingWithoutEmailVerification() throws {
    let id = UUID()
    let account = try OperatorAccount(id: id, email: "  Engineer@External.example  ", name: " Engineer ")
    #expect(account.id == id)
    #expect(account.email == "engineer@external.example")
    #expect(account.name == "Engineer")
    #expect(account.state == .pending)
    #expect(account.emailVerifiedAt == nil)
    #expect(OperatorAccount.schema != User.schema)
}

@Test func operatorAccountRejectsMalformedOrControlCharacterIdentity() {
    for email in ["", "invalid", "a@@example.com", "a b@example.com", "a\u{0000}@example.com"] {
        #expect(throws: OperatorAccountError.invalidEmail) {
            try OperatorAccount(email: email, name: "Engineer")
        }
    }
    for name in ["", "  ", "Engineer\u{0000}", String(repeating: "a", count: 101)] {
        #expect(throws: OperatorAccountError.invalidName) {
            try OperatorAccount(email: "engineer@example.com", name: name)
        }
    }
}
