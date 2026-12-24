import Foundation
import Testing
import RegistryCore
@testable import RegistryAPI

struct AccountSocialProofContextTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let revision = String(repeating: "a", count: 64)

    @Test
    func authorizationIsBoundToActorAttemptSessionBrowserAndProvider() throws {
        let tokens = try TokenHasher(pepper: "social-proof-context-fixture")
        let user = UUID(), id = UUID(), intentID = UUID()
        let intent = AccountCredentialController.Intent(id: intentID, kind: .link, target: "google", locale: "ko")
        let context = AccountSocialProofContext(version: 1, intent: intent, provider: .github, revision: revision,
            origin: "https://console.example.com", sessionHash: revision, bindingHash: revision,
            issuedAt: 1_800_000_000, expiresAt: 1_800_000_300,
            payload: .authorization(verifier: String(repeating: "v", count: 43), nonce: String(repeating: "n", count: 43)))
        let row = AuthenticationChallenge()
        row.id = id; row.$user.id = user; row.purpose = AccountChallengePurpose.socialReauthentication.rawValue
        row.expiresAt = now.addingTimeInterval(300)
        row.context = try context.seal(tokens: tokens, id: id, userID: user, now: now)
        func open(actor: UUID? = nil, provider: SocialLoginProvider = .github,
                  selectedRevision: String? = nil, session: String? = nil, browser: String? = nil,
                  intent: UUID? = nil, time: Date? = nil) throws -> AccountSocialProofContext {
            let binding = AccountActionBinding(intentID: intent ?? intentID, action: .link(.google),
                sessionHash: session ?? revision, bindingHash: browser ?? revision,
                origin: context.origin, locale: "ko")
            return try AccountSocialProofContext.open(row, tokens: tokens, userID: actor ?? user,
                provider: provider, revision: selectedRevision ?? revision, binding: binding, now: time ?? now)
        }
        #expect(try open().intent.id == intentID)
        #expect(throws: (any Error).self) { try open(actor: UUID()) }
        #expect(throws: (any Error).self) { try open(provider: .google) }
        #expect(throws: (any Error).self) { try open(selectedRevision: String(repeating: "b", count: 64)) }
        #expect(throws: (any Error).self) { try open(session: String(repeating: "b", count: 64)) }
        #expect(throws: (any Error).self) { try open(browser: String(repeating: "b", count: 64)) }
        #expect(throws: (any Error).self) { try open(intent: UUID()) }
        #expect(throws: (any Error).self) { try open(time: now.addingTimeInterval(300)) }
        row.id = UUID()
        #expect(throws: (any Error).self) { try open() }
        #expect(String(reflecting: context) == "AccountSocialProofContext([REDACTED])")
        let body = AccountSocialProofController.MFA(intentID: intentID, code: "123456", recoveryCode: "private-recovery-fixture")
        #expect(String(reflecting: body) == "AccountSocialProofController.MFA([REDACTED])")
    }

    @Test
    func mfaRequiresMatchingSocialSourceAndFreshVerification() throws {
        let intent = AccountCredentialController.Intent(id: UUID(), kind: .link, target: "google", locale: "en")
        func value(source: AccountCredentialSource, verifiedAt: Int64) -> AccountSocialProofContext {
            AccountSocialProofContext(version: 1, intent: intent, provider: .github, revision: revision,
                origin: "https://console.example.com", sessionHash: revision, bindingHash: revision,
                issuedAt: 1_800_000_000, expiresAt: 1_800_000_300,
                payload: .mfa(source: source, verifiedAt: verifiedAt))
        }
        let source = AccountCredentialSource.social(id: UUID(), provider: .github, revision: revision, configurationRevision: revision)
        #expect(throws: Never.self) { try value(source: source, verifiedAt: 1_800_000_000).validate(now: now) }
        #expect(throws: (any Error).self) { try value(source: .password(revision: revision), verifiedAt: 1_800_000_000).validate(now: now) }
        #expect(throws: (any Error).self) { try value(source: .social(id: UUID(), provider: .google, revision: revision,
            configurationRevision: revision), verifiedAt: 1_800_000_000).validate(now: now) }
        #expect(throws: (any Error).self) { try value(source: source, verifiedAt: 1_799_999_999).validate(now: now) }
        #expect(throws: (any Error).self) { try value(source: source, verifiedAt: 1_800_000_001).validate(now: now) }
    }

    @Test
    func targetAuthorizationCannotBeReusedAsCurrentAccountReauthentication() throws {
        let tokens = try TokenHasher(pepper: "social-link-context-fixture"), user = UUID(), id = UUID(), intentID = UUID()
        let intent = AccountCredentialController.Intent(id: intentID, kind: .link, target: "google", locale: "ko")
        var context = AccountSocialProofContext(version: 1, intent: intent, provider: .google, revision: revision,
            origin: "https://console.example.com", sessionHash: revision, bindingHash: revision,
            issuedAt: 1_800_000_000, expiresAt: 1_800_000_300,
            payload: .authorization(verifier: String(repeating: "v", count: 43), nonce: String(repeating: "n", count: 43)))
        #expect(throws: (any Error).self) { try context.seal(tokens: tokens, id: id, userID: user, now: now, purpose: .socialLink) }
        context.proofHash = revision
        #expect(throws: (any Error).self) { try context.seal(tokens: tokens, id: id, userID: user, now: now) }
        let row = AuthenticationChallenge()
        row.id = id; row.$user.id = user; row.purpose = AccountChallengePurpose.socialLink.rawValue
        row.expiresAt = now.addingTimeInterval(300)
        row.context = try context.seal(tokens: tokens, id: id, userID: user, now: now, purpose: .socialLink)
        let binding = AccountActionBinding(intentID: intentID, action: .link(.google), sessionHash: revision,
            bindingHash: revision, origin: context.origin, locale: "ko")
        #expect(try AccountSocialProofContext.open(row, tokens: tokens, userID: user, provider: .google,
            revision: revision, binding: binding, now: now, purpose: .socialLink).proofHash == revision)
        #expect(throws: (any Error).self) { try AccountSocialProofContext.open(row, tokens: tokens, userID: user, provider: .google,
            revision: revision, binding: binding, now: now) }
        context.proofHash = "raw-proof-is-not-a-hash"
        #expect(throws: (any Error).self) { try context.seal(tokens: tokens, id: id, userID: user, now: now, purpose: .socialLink) }
    }
}
