import Foundation
import RegistryCore

enum AccountCredentialAction: Codable, Equatable, Sendable {
    case link(SocialLoginProvider)
    case unlink(UUID)
    case setPassword
    case removePassword
    case registerPasskey
    case removePasskey(UUID)

    var auditAction: String {
        switch self {
        case .link: "account.identity.linked"
        case .unlink: "account.identity.unlinked"
        case .setPassword: "account.password.set"
        case .removePassword: "account.password.removed"
        case .registerPasskey: "account.passkey.registered"
        case .removePasskey: "account.passkey.removed"
        }
    }

    func auditSubject(userID: UUID, intentID: UUID) -> String {
        switch self {
        case let .link(provider): "provider:" + provider.rawValue
        case let .unlink(id): "identity:" + id.uuidString
        case let .removePasskey(id): "passkey:" + id.uuidString
        case .registerPasskey: "intent:" + intentID.uuidString
        case .setPassword, .removePassword: userID.uuidString
        }
    }
}

enum AccountCredentialSource: Codable, Equatable, Sendable {
    case password(revision: String)
    case passkey(id: UUID, relyingPartyID: String, revision: String)
    case social(id: UUID, provider: SocialLoginProvider, revision: String, configurationRevision: String)
    case sso(id: UUID, organizationID: UUID, revision: String, configurationRevision: UUID)

    func validate() throws {
        switch self {
        case let .password(revision):
            guard Checksum.isSHA256Hex(revision) else { throw AccountActionContext.Failure.invalid }
        case let .passkey(_, relyingPartyID, revision):
            guard Checksum.isSHA256Hex(revision), (1...253).contains(relyingPartyID.utf8.count),
                  !relyingPartyID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { throw AccountActionContext.Failure.invalid }
        case let .social(_, _, revision, configurationRevision):
            guard Checksum.isSHA256Hex(revision), Checksum.isSHA256Hex(configurationRevision)
            else { throw AccountActionContext.Failure.invalid }
        case let .sso(_, _, revision, _):
            guard Checksum.isSHA256Hex(revision) else { throw AccountActionContext.Failure.invalid }
        }
    }
}

/// A verified action, never a login session or an unverified provider attempt.
struct AccountActionContext: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let version: Int
    let intentID: UUID
    let action: AccountCredentialAction
    let source: AccountCredentialSource
    let sessionHash: String
    let bindingHash: String
    let origin: String
    let locale: String
    let issuedAt: Int64
    let expiresAt: Int64

    var description: String { "AccountActionContext([REDACTED])" }
    var debugDescription: String { description }

    enum Failure: Error { case invalid }

    private func validate(now: Date) throws {
        let time = now.timeIntervalSince1970, issued = Double(issuedAt), expires = Double(expiresAt)
        guard version == 1, time.isFinite, issued <= time, time < expires,
              expires > issued, expires - issued <= 300,
              Checksum.isSHA256Hex(sessionHash), Checksum.isSHA256Hex(bindingHash),
              ["ko", "en", "ja"].contains(locale), origin.utf8.count <= 2048,
              let url = URLComponents(string: origin), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path),
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host ?? ""))
        else { throw Failure.invalid }
        try source.validate()
    }

    func seal(tokens: TokenHasher, challengeID: UUID, userID: UUID, now: Date) throws -> Data {
        try validate(now: now)
        let data = try JSONEncoder().encode(self)
        guard data.count <= 4068 else { throw Failure.invalid }
        return try tokens.sealAccountChallenge(data, challengeID: challengeID, userID: userID, purpose: .proof)
    }

    static func open(_ encrypted: Data, tokens: TokenHasher, challengeID: UUID, userID: UUID,
                     intentID: UUID, action: AccountCredentialAction, sessionHash: String, bindingHash: String,
                     origin: String, now: Date) throws -> Self {
        guard encrypted.count <= 4096 else { throw Failure.invalid }
        let data = try tokens.openAccountChallenge(encrypted, challengeID: challengeID, userID: userID, purpose: .proof)
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.validate(now: now)
        guard value.intentID == intentID, value.action == action, value.origin == origin,
              TokenHasher.constantTimeEquals(value.sessionHash, sessionHash),
              TokenHasher.constantTimeEquals(value.bindingHash, bindingHash) else { throw Failure.invalid }
        return value
    }
}
