import Foundation
import RegistryCore
import Testing

struct OperatorChallengeCryptoTests {
    @Test func contextCannotMoveAcrossRealmActorPurposeAttemptOrKey() throws {
        let tokens = try TokenHasher(pepper: "operator-context-fixture"), id = UUID(), actor = UUID()
        let payload = Data("synthetic context".utf8)
        let encrypted = try tokens.sealOperatorChallenge(payload, challengeID: id, operatorID: actor, purpose: .enrollment)
        #expect(try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: actor, purpose: .enrollment) == payload)
        #expect(throws: (any Error).self) { try tokens.openOperatorChallenge(encrypted, challengeID: UUID(), operatorID: actor, purpose: .enrollment) }
        #expect(throws: (any Error).self) { try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: UUID(), purpose: .enrollment) }
        #expect(throws: (any Error).self) { try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: nil, purpose: .enrollment) }
        #expect(throws: (any Error).self) { try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: actor, purpose: .login) }
        #expect(throws: (any Error).self) { try TokenHasher(pepper: "other-key").openOperatorChallenge(encrypted, challengeID: id, operatorID: actor, purpose: .enrollment) }
        #expect(throws: (any Error).self) { try tokens.openAccountChallenge(encrypted, challengeID: id, userID: actor, purpose: .passkeyRegistration) }
        var tampered = encrypted
        tampered[tampered.startIndex] ^= 1
        #expect(throws: (any Error).self) { try tokens.openOperatorChallenge(tampered, challengeID: id, operatorID: actor, purpose: .enrollment) }
    }
}
