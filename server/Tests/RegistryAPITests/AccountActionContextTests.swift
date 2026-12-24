import Testing
import Foundation
import RegistryCore
@testable import RegistryAPI

struct AccountActionContextTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let session = String(repeating: "a", count: 64), binding = String(repeating: "b", count: 64)
    private let origin = "https://console.example.com"

    private func context(intent: UUID, version: Int = 1, issued: Int64 = 1_800_000_000,
                         expires: Int64 = 1_800_000_300, locale: String = "ko",
                         source: AccountCredentialSource = .password(revision: String(repeating: "c", count: 64))) -> AccountActionContext {
        AccountActionContext(version: version, intentID: intent, action: .link(.github), source: source,
            sessionHash: session, bindingHash: binding, origin: origin, locale: locale, issuedAt: issued, expiresAt: expires)
    }

    @Test
    func actorAttemptIntentActionSessionBrowserAndOriginAreBound() throws {
        let tokens = try TokenHasher(pepper: "action-context-fixture"), user = UUID(), challenge = UUID(), intent = UUID()
        let value = context(intent: intent), encrypted = try value.seal(tokens: tokens, challengeID: challenge, userID: user, now: now)
        func open(userID: UUID? = nil, challengeID: UUID? = nil, intentID: UUID? = nil,
                  action: AccountCredentialAction = .link(.github), sessionHash: String? = nil,
                  bindingHash: String? = nil, selectedOrigin: String? = nil) throws -> AccountActionContext {
            try AccountActionContext.open(encrypted, tokens: tokens, challengeID: challengeID ?? challenge,
                userID: userID ?? user, intentID: intentID ?? intent, action: action, sessionHash: sessionHash ?? session,
                bindingHash: bindingHash ?? binding, origin: selectedOrigin ?? origin, now: now)
        }
        #expect(try open().source == value.source)
        #expect(throws: (any Error).self) { try open(userID: UUID()) }
        #expect(throws: (any Error).self) { try open(challengeID: UUID()) }
        #expect(throws: (any Error).self) { try open(intentID: UUID()) }
        for action in [AccountCredentialAction.link(.google), .unlink(UUID()), .setPassword, .removePassword,
                       .registerPasskey, .removePasskey(UUID())] {
            #expect(throws: (any Error).self) { try open(action: action) }
        }
        #expect(throws: (any Error).self) { try open(sessionHash: String(repeating: "d", count: 64)) }
        #expect(throws: (any Error).self) { try open(bindingHash: String(repeating: "e", count: 64)) }
        #expect(throws: (any Error).self) { try open(selectedOrigin: "https://old.example.com") }
    }

    @Test
    func expiryFutureIssuedVersionAndMalformedSnapshotsAreRejected() throws {
        let tokens = try TokenHasher(pepper: "action-context-fixture"), user = UUID(), challenge = UUID(), intent = UUID()
        let encrypted = try context(intent: intent).seal(tokens: tokens, challengeID: challenge, userID: user, now: now)
        #expect(throws: (any Error).self) { try AccountActionContext.open(encrypted, tokens: tokens, challengeID: challenge, userID: user,
            intentID: intent, action: .link(.github), sessionHash: session, bindingHash: binding, origin: origin,
            now: now.addingTimeInterval(300)) }
        let invalid = [context(intent: intent, version: 2), context(intent: intent, issued: 1_800_000_001),
                       context(intent: intent, expires: 1_800_000_301), context(intent: intent, expires: 1_800_000_000),
                       context(intent: intent, locale: "invalid"), context(intent: intent, source: .password(revision: "raw-password")),
                       context(intent: intent, source: .passkey(id: UUID(), relyingPartyID: "", revision: session)),
                       context(intent: intent, source: .social(id: UUID(), provider: .github, revision: session, configurationRevision: ""))]
        for value in invalid {
            #expect(throws: (any Error).self) { try value.seal(tokens: tokens, challengeID: challenge, userID: user, now: now) }
        }
        #expect(throws: (any Error).self) { try context(intent: intent).seal(tokens: tokens, challengeID: challenge, userID: user,
            now: Date(timeIntervalSince1970: .nan)) }
    }

    @Test
    func providerAttemptCiphertextAndOversizedPayloadCannotBecomeVerifiedProof() throws {
        let tokens = try TokenHasher(pepper: "action-context-fixture"), user = UUID(), challenge = UUID(), intent = UUID()
        let data = try JSONEncoder().encode(context(intent: intent))
        for purpose in AccountChallengePurpose.allCases where purpose != .proof {
            let attempt = try tokens.sealAccountChallenge(data, challengeID: challenge, userID: user, purpose: purpose)
            #expect(throws: (any Error).self) { try AccountActionContext.open(attempt, tokens: tokens, challengeID: challenge, userID: user,
                intentID: intent, action: .link(.github), sessionHash: session, bindingHash: binding, origin: origin, now: now) }
        }
        #expect(throws: (any Error).self) { try AccountActionContext.open(Data(count: 4097), tokens: tokens, challengeID: challenge, userID: user,
            intentID: intent, action: .link(.github), sessionHash: session, bindingHash: binding, origin: origin, now: now) }
        let description = String(reflecting: context(intent: intent))
        #expect(!description.contains(session))
        #expect(description == "AccountActionContext([REDACTED])")
    }
}
