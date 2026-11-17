import Foundation
import RegistryCore
import XCTest

final class OperatorChallengeCryptoTests: XCTestCase {
    func testContextCannotMoveAcrossRealmActorPurposeAttemptOrKey() throws {
        let tokens = try TokenHasher(pepper: "operator-context-fixture"), id = UUID(), actor = UUID()
        let payload = Data("synthetic context".utf8)
        let encrypted = try tokens.sealOperatorChallenge(payload, challengeID: id, operatorID: actor, purpose: .enrollment)
        XCTAssertEqual(try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: actor, purpose: .enrollment), payload)
        XCTAssertThrowsError(try tokens.openOperatorChallenge(encrypted, challengeID: UUID(), operatorID: actor, purpose: .enrollment))
        XCTAssertThrowsError(try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: UUID(), purpose: .enrollment))
        XCTAssertThrowsError(try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: nil, purpose: .enrollment))
        XCTAssertThrowsError(try tokens.openOperatorChallenge(encrypted, challengeID: id, operatorID: actor, purpose: .login))
        XCTAssertThrowsError(try TokenHasher(pepper: "other-key").openOperatorChallenge(encrypted, challengeID: id, operatorID: actor, purpose: .enrollment))
        XCTAssertThrowsError(try tokens.openAccountChallenge(encrypted, challengeID: id, userID: actor, purpose: .passkeyRegistration))
        var tampered = encrypted
        tampered[tampered.startIndex] ^= 1
        XCTAssertThrowsError(try tokens.openOperatorChallenge(tampered, challengeID: id, operatorID: actor, purpose: .enrollment))
    }
}
