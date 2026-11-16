import Foundation
import RegistryCore

struct AccountSSOProofContext: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    enum ProtocolKind: String, Codable, Sendable { case oidc, saml }
    enum Payload: Codable, Sendable {
        case authorization(verifier: String?, nonce: String)
        case verified(authenticatedAt: Int64)
    }
    let version: Int
    let intent: AccountCredentialController.Intent
    let source: AccountCredentialSource
    let protocolKind: ProtocolKind
    let origin: String
    let sessionHash: String
    let bindingHash: String
    let issuedAt: Int64
    let expiresAt: Int64
    let payload: Payload

    var description: String { "AccountSSOProofContext([REDACTED])" }
    var debugDescription: String { description }

    func validate(now: Date, purpose: AccountChallengePurpose) throws {
        let time = now.timeIntervalSince1970
        guard version == 1, time.isFinite, issuedAt >= 0, Double(issuedAt) <= time, time < Double(expiresAt),
              Double(expiresAt) - Double(issuedAt) > 0, Double(expiresAt) - Double(issuedAt) <= 300,
              Checksum.isSHA256Hex(sessionHash), Checksum.isSHA256Hex(bindingHash),
              case .sso = source, origin.utf8.count <= 2048,
              let url = URLComponents(string: origin), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, ["", "/"].contains(url.path),
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host ?? ""))
        else { throw AccountActionProofStore.Failure.invalidProof }
        try source.validate(); _ = try intent.action()
        func safe(_ value: String, range: ClosedRange<Int>) -> Bool {
            range.contains(value.utf8.count) && value.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95, 126].contains($0)
            }
        }
        switch payload {
        case let .authorization(verifier, nonce):
            guard purpose == .ssoReauthentication, safe(nonce, range: 32...128) else { throw AccountActionProofStore.Failure.invalidProof }
            switch protocolKind {
            case .oidc:
                guard let verifier, safe(verifier, range: 43...128) else { throw AccountActionProofStore.Failure.invalidProof }
            case .saml:
                guard verifier == nil, nonce.hasPrefix("_") else { throw AccountActionProofStore.Failure.invalidProof }
            }
        case let .verified(authenticatedAt):
            guard purpose == .ssoResult, protocolKind == .saml,
                  SSOAuthenticationTime.verified(Double(authenticatedAt), startedAt: Date(timeIntervalSince1970: Double(issuedAt)), now: now) != nil
            else { throw AccountActionProofStore.Failure.invalidProof }
        }
    }

    func matchesBrowser(origin: String, bindingHash: String) -> Bool {
        TokenHasher.constantTimeEquals(self.origin, origin) && TokenHasher.constantTimeEquals(self.bindingHash, bindingHash)
    }

    func actionBinding(sessionHash: String, bindingHash: String, origin: String) throws -> AccountActionBinding {
        guard matchesBrowser(origin: origin, bindingHash: bindingHash), TokenHasher.constantTimeEquals(self.sessionHash, sessionHash)
        else { throw AccountActionProofStore.Failure.invalidProof }
        return AccountActionBinding(intentID: intent.id, action: try intent.action(), sessionHash: sessionHash,
            bindingHash: bindingHash, origin: origin, locale: intent.locale)
    }

    func seal(tokens: TokenHasher, id: UUID, userID: UUID, purpose: AccountChallengePurpose, now: Date) throws -> Data {
        try validate(now: now, purpose: purpose)
        let data = try JSONEncoder().encode(self)
        guard data.count <= 4068 else { throw AccountActionProofStore.Failure.invalidProof }
        return try tokens.sealAccountChallenge(data, challengeID: id, userID: userID, purpose: purpose)
    }

    static func open(_ row: AuthenticationChallenge, tokens: TokenHasher, purpose: AccountChallengePurpose, now: Date) throws -> Self {
        guard row.purpose == purpose.rawValue, let userID = row.$user.id, let encrypted = row.context, encrypted.count <= 4096 else { throw AccountActionProofStore.Failure.invalidProof }
        let data = try tokens.openAccountChallenge(encrypted, challengeID: row.requireID(), userID: userID, purpose: purpose)
        let context = try JSONDecoder().decode(Self.self, from: data)
        try context.validate(now: now, purpose: purpose)
        guard row.expiresAt.timeIntervalSince1970 == Double(context.expiresAt), TokenHasher.constantTimeEquals(row.bindingHash, context.bindingHash)
        else { throw AccountActionProofStore.Failure.invalidProof }
        return context
    }
}
