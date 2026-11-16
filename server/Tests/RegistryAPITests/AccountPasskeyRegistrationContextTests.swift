import Foundation
import XCTest
import RegistryCore
@testable import RegistryAPI

final class AccountPasskeyRegistrationContextTests: XCTestCase {
    func testRegistrationCannotBecomeAnExistingCredentialProof() throws {
        let tokens = try TokenHasher(pepper: "registration-context-fixture"), user = UUID(), id = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000), digest = String(repeating: "a", count: 64)
        let intent = AccountCredentialController.Intent(id: UUID(), kind: .registerPasskey, target: nil, locale: "ko")
        var context = AccountPasskeyProofController.Context(version: 1, intent: intent, sessionHash: digest,
            bindingHash: digest, origin: "https://console.example.com", relyingPartyID: "console.example.com",
            challenge: PasskeyController.base64(Data(repeating: 1, count: 32)), expiresAt: 1_800_000_300)
        let binding = AccountActionBinding(intentID: intent.id, action: .registerPasskey, sessionHash: digest,
            bindingHash: digest, origin: context.origin, locale: "ko")
        XCTAssertThrowsError(try context.seal(tokens: tokens, id: id, userID: user, purpose: .passkeyRegistration))
        context.proofHash = digest
        XCTAssertThrowsError(try context.seal(tokens: tokens, id: id, userID: user))
        let row = AuthenticationChallenge()
        row.id = id; row.$user.id = user; row.purpose = AccountChallengePurpose.passkeyRegistration.rawValue
        row.expiresAt = now.addingTimeInterval(300)
        row.context = try context.seal(tokens: tokens, id: id, userID: user, purpose: .passkeyRegistration)
        XCTAssertEqual(try AccountPasskeyProofController.Context.open(row, tokens: tokens, userID: user,
            intentID: intent.id, binding: binding, relyingPartyID: context.relyingPartyID, challenge: context.challenge,
            now: now, purpose: .passkeyRegistration).proofHash, digest)
        XCTAssertThrowsError(try AccountPasskeyProofController.Context.open(row, tokens: tokens, userID: user,
            intentID: intent.id, binding: binding, relyingPartyID: context.relyingPartyID, challenge: context.challenge, now: now))
        XCTAssertThrowsError(try AccountPasskeyProofController.Context.open(row, tokens: tokens, userID: UUID(),
            intentID: intent.id, binding: binding, relyingPartyID: context.relyingPartyID, challenge: context.challenge,
            now: now, purpose: .passkeyRegistration))
        XCTAssertThrowsError(try AccountPasskeyProofController.Context.open(row, tokens: tokens, userID: user,
            intentID: intent.id, binding: binding, relyingPartyID: "app.example.com", challenge: context.challenge,
            now: now, purpose: .passkeyRegistration))
        XCTAssertThrowsError(try AccountPasskeyProofController.Context.open(row, tokens: tokens, userID: user,
            intentID: intent.id, binding: binding, relyingPartyID: context.relyingPartyID, challenge: context.challenge,
            now: now.addingTimeInterval(300), purpose: .passkeyRegistration))
        context.proofHash = "plaintext-is-not-a-proof-hash"
        XCTAssertThrowsError(try context.seal(tokens: tokens, id: id, userID: user, purpose: .passkeyRegistration))
    }
}
