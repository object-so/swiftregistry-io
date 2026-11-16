import Foundation
import Testing
@testable import RegistryCore

@Suite struct AccountChallengeEncryptionTests {
    @Test func ciphertextIsRandomizedAndBoundToActorAttemptAndPurpose() throws {
        let tokens = try TokenHasher(pepper: "account-challenge-fixture")
        let user = UUID(), challenge = UUID(), data = Data("verified account action".utf8)
        for purpose in AccountChallengePurpose.allCases {
            let encrypted = try tokens.sealAccountChallenge(data, challengeID: challenge, userID: user, purpose: purpose)
            #expect(try tokens.openAccountChallenge(encrypted, challengeID: challenge, userID: user, purpose: purpose) == data)
            #expect(try tokens.sealAccountChallenge(data, challengeID: challenge, userID: user, purpose: purpose) != encrypted)
            #expect(throws: (any Error).self) {
                try tokens.openAccountChallenge(encrypted, challengeID: UUID(), userID: user, purpose: purpose)
            }
            #expect(throws: (any Error).self) {
                try tokens.openAccountChallenge(encrypted, challengeID: challenge, userID: UUID(), purpose: purpose)
            }
            for other in AccountChallengePurpose.allCases where other != purpose {
                #expect(throws: (any Error).self) {
                    try tokens.openAccountChallenge(encrypted, challengeID: challenge, userID: user, purpose: other)
                }
            }
        }
    }

    @Test func tamperingTruncationAndWrongPepperAreRejected() throws {
        let tokens = try TokenHasher(pepper: "account-challenge-fixture"), other = try TokenHasher(pepper: "other-fixture")
        let user = UUID(), challenge = UUID()
        let encrypted = try tokens.sealAccountChallenge(Data("action context".utf8), challengeID: challenge, userID: user, purpose: .proof)
        for index in [0, encrypted.count / 2, encrypted.count - 1] {
            var altered = encrypted
            altered[index] ^= 1
            #expect(throws: (any Error).self) {
                try tokens.openAccountChallenge(altered, challengeID: challenge, userID: user, purpose: .proof)
            }
        }
        for size in [0, 1, 27, encrypted.count - 1] {
            #expect(throws: (any Error).self) {
                try tokens.openAccountChallenge(Data(encrypted.prefix(size)), challengeID: challenge, userID: user, purpose: .proof)
            }
        }
        #expect(throws: (any Error).self) {
            try other.openAccountChallenge(encrypted, challengeID: challenge, userID: user, purpose: .proof)
        }
    }

    @Test func existingLoginAndStoredSecretDomainsCannotBecomeAccountProofs() throws {
        let tokens = try TokenHasher(pepper: "account-challenge-fixture")
        let user = UUID(), challenge = UUID(), data = Data("context".utf8)
        let proof = try tokens.sealAccountChallenge(data, challengeID: challenge, userID: user, purpose: .proof)
        let unrelated = [try tokens.sealTOTP(data, userID: user),
                         try tokens.sealSSO(data, organizationID: user),
                         try tokens.sealWebhook(data, webhookID: user)]
        for encrypted in unrelated {
            #expect(throws: (any Error).self) {
                try tokens.openAccountChallenge(encrypted, challengeID: challenge, userID: user, purpose: .proof)
            }
        }
        for provider in SocialLoginProvider.allCases {
            let login = try tokens.sealSocialLogin(data, attemptID: challenge, provider: provider)
            #expect(throws: (any Error).self) {
                try tokens.openAccountChallenge(login, challengeID: challenge, userID: user, purpose: .proof)
            }
            #expect(throws: (any Error).self) {
                try tokens.openSocialLogin(proof, attemptID: challenge, provider: provider)
            }
        }
    }
}
