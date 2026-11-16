import Foundation
import RegistryCore
import XCTest
@testable import RegistryAPI

final class AccountSSOProofContextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let userID = UUID(), identityID = UUID(), orgID = UUID(), revision = UUID()
    private let session = String(repeating: "a", count: 64), binding = String(repeating: "b", count: 64)
    private let origin = "https://console.fixture.invalid"

    private func context(kind: AccountSSOProofContext.ProtocolKind = .oidc,
                         payload: AccountSSOProofContext.Payload? = nil, ttl: Int64 = 300,
                         source: AccountCredentialSource? = nil) -> AccountSSOProofContext {
        AccountSSOProofContext(version: 1, intent: .init(id: UUID(), kind: .setPassword, target: nil, locale: "en"),
            source: source ?? .sso(id: identityID, organizationID: orgID, revision: String(repeating: "c", count: 64), configurationRevision: revision),
            protocolKind: kind, origin: origin, sessionHash: session, bindingHash: binding,
            issuedAt: 1_800_000_000, expiresAt: 1_800_000_000 + ttl,
            payload: payload ?? .authorization(verifier: kind == .oidc ? String(repeating: "v", count: 43) : nil,
                nonce: kind == .oidc ? String(repeating: "n", count: 43) : "_" + UUID().uuidString))
    }
    private func row(_ context: AccountSSOProofContext, purpose: AccountChallengePurpose, tokens: TokenHasher) throws -> AuthenticationChallenge {
        let row = AuthenticationChallenge(); row.id = UUID(); row.$user.id = userID
        row.tokenHash = tokens.hash("fixture-state"); row.bindingHash = binding; row.passwordHash = nil
        row.purpose = purpose.rawValue; row.attempts = 0; row.expiresAt = Date(timeIntervalSince1970: Double(context.expiresAt))
        row.context = try context.seal(tokens: tokens, id: row.requireID(), userID: userID, purpose: purpose, now: now)
        return row
    }

    func testCiphertextBindsRowUserPurposeAndBrowserSessionAction() throws {
        let tokens = try TokenHasher(pepper: "sso-context-fixture"), value = context()
        let row = try row(value, purpose: .ssoReauthentication, tokens: tokens)
        let decoded = try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoReauthentication, now: now)
        let action = try decoded.actionBinding(sessionHash: session, bindingHash: binding, origin: origin)
        XCTAssertEqual(action.intentID, value.intent.id); XCTAssertEqual(action.action, .setPassword)
        XCTAssertThrowsError(try decoded.actionBinding(sessionHash: String(repeating: "d", count: 64), bindingHash: binding, origin: origin))
        XCTAssertThrowsError(try decoded.actionBinding(sessionHash: session, bindingHash: String(repeating: "d", count: 64), origin: origin))
        XCTAssertThrowsError(try decoded.actionBinding(sessionHash: session, bindingHash: binding, origin: "https://other.fixture.invalid"))
        let originalID = row.id; row.id = UUID()
        XCTAssertThrowsError(try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoReauthentication, now: now))
        row.id = originalID; row.$user.id = UUID()
        XCTAssertThrowsError(try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoReauthentication, now: now))
        row.$user.id = userID; row.purpose = AccountChallengePurpose.ssoResult.rawValue
        XCTAssertThrowsError(try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoResult, now: now))
        XCTAssertEqual(String(reflecting: decoded), "AccountSSOProofContext([REDACTED])")
    }

    func testSAMLBrowserCheckDoesNotReplaceTheFinalSessionCheck() throws {
        let tokens = try TokenHasher(pepper: "sso-context-fixture")
        let value = context(kind: .saml, payload: .verified(authenticatedAt: 1_799_999_999))
        let row = try row(value, purpose: .ssoResult, tokens: tokens)
        let decoded = try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoResult, now: now)
        XCTAssertTrue(decoded.matchesBrowser(origin: origin, bindingHash: binding))
        XCTAssertThrowsError(try decoded.actionBinding(sessionHash: String(repeating: "d", count: 64), bindingHash: binding, origin: origin))
        XCTAssertNoThrow(try decoded.actionBinding(sessionHash: session, bindingHash: binding, origin: origin))
        XCTAssertThrowsError(try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoReauthentication, now: now))
    }

    func testMalformedProtocolStagesAndExpiryCannotBecomeProofs() throws {
        let tokens = try TokenHasher(pepper: "sso-context-fixture")
        for value in [context(ttl: 0), context(ttl: 301), context(source: .password(revision: String(repeating: "a", count: 64))),
                      context(payload: .authorization(verifier: nil, nonce: String(repeating: "n", count: 43))),
                      context(kind: .saml, payload: .authorization(verifier: String(repeating: "v", count: 43), nonce: "_" + UUID().uuidString))] {
            XCTAssertThrowsError(try value.seal(tokens: tokens, id: UUID(), userID: userID, purpose: .ssoReauthentication, now: now))
        }
        XCTAssertThrowsError(try context(payload: .verified(authenticatedAt: 1_800_000_000)).seal(tokens: tokens, id: UUID(), userID: userID, purpose: .ssoResult, now: now))
        let value = context(), row = try row(value, purpose: .ssoReauthentication, tokens: tokens)
        XCTAssertThrowsError(try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoReauthentication, now: now.addingTimeInterval(300)))
        row.bindingHash = String(repeating: "d", count: 64)
        XCTAssertThrowsError(try AccountSSOProofContext.open(row, tokens: tokens, purpose: .ssoReauthentication, now: now))
    }
}
