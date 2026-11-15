import Foundation
import RegistryCore

struct AccountSocialProofContext: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    enum Payload: Codable, Sendable {
        case authorization(verifier: String, nonce: String)
        case mfa(source: AccountCredentialSource, verifiedAt: Int64)
    }
    let version: Int
    let intent: AccountCredentialController.Intent
    let provider: SocialLoginProvider
    let revision: String
    let origin: String
    let sessionHash: String
    let bindingHash: String
    let issuedAt: Int64
    let expiresAt: Int64
    let payload: Payload
    var proofHash: String? = nil
    var description: String { "AccountSocialProofContext([REDACTED])" }
    var debugDescription: String { description }

    func validate(now: Date) throws {
        let time = now.timeIntervalSince1970
        guard version == 1, time.isFinite, Double(issuedAt) <= time, time < Double(expiresAt),
              Double(expiresAt) - Double(issuedAt) > 0, Double(expiresAt) - Double(issuedAt) <= 300,
              Checksum.isSHA256Hex(revision), Checksum.isSHA256Hex(sessionHash), Checksum.isSHA256Hex(bindingHash),
              origin.utf8.count <= 2048, let url = URLComponents(string: origin), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, ["", "/"].contains(url.path),
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host ?? ""))
        else { throw AccountActionProofStore.Failure.invalidProof }
        _ = try intent.action()
        if let proofHash {
            guard Checksum.isSHA256Hex(proofHash), try intent.action() == .link(provider),
                  case .authorization = payload else { throw AccountActionProofStore.Failure.invalidProof }
        }
        switch payload {
        case let .authorization(verifier, nonce):
            for value in [verifier, nonce] {
                guard (43...128).contains(value.utf8.count), value.utf8.allSatisfy({
                    (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95, 126].contains($0)
                }) else { throw AccountActionProofStore.Failure.invalidProof }
            }
        case let .mfa(source, verifiedAt):
            try source.validate()
            guard case let .social(_, sourceProvider, _, configurationRevision) = source,
                  sourceProvider == provider, configurationRevision == revision,
                  Double(issuedAt) <= Double(verifiedAt), Double(verifiedAt) <= time, time - Double(verifiedAt) <= 300
            else { throw AccountActionProofStore.Failure.invalidProof }
        }
    }

    func seal(tokens: TokenHasher, id: UUID, userID: UUID, now: Date,
              purpose: AccountChallengePurpose = .socialReauthentication) throws -> Data {
        guard [.socialReauthentication, .socialLink].contains(purpose),
              (proofHash != nil) == (purpose == .socialLink) else { throw AccountActionProofStore.Failure.invalidProof }
        try validate(now: now)
        let data = try JSONEncoder().encode(self)
        guard data.count <= 4068 else { throw AccountActionProofStore.Failure.invalidProof }
        return try tokens.sealAccountChallenge(data, challengeID: id, userID: userID, purpose: purpose)
    }

    static func open(_ row: AuthenticationChallenge, tokens: TokenHasher, userID: UUID,
                     provider: SocialLoginProvider, revision: String, binding: AccountActionBinding, now: Date,
                     purpose: AccountChallengePurpose = .socialReauthentication) throws -> Self {
        guard [.socialReauthentication, .socialLink].contains(purpose),
              let encrypted = row.context, encrypted.count <= 4096 else { throw AccountActionProofStore.Failure.invalidProof }
        let data = try tokens.openAccountChallenge(encrypted, challengeID: row.requireID(), userID: userID, purpose: purpose)
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.validate(now: now)
        guard (value.proofHash != nil) == (purpose == .socialLink), row.purpose == purpose.rawValue, row.$user.id == userID,
              row.expiresAt.timeIntervalSince1970 == Double(value.expiresAt), value.provider == provider,
              value.intent.id == binding.intentID, try value.intent.action() == binding.action,
              value.origin == binding.origin, TokenHasher.constantTimeEquals(value.revision, revision),
              TokenHasher.constantTimeEquals(value.sessionHash, binding.sessionHash),
              TokenHasher.constantTimeEquals(value.bindingHash, binding.bindingHash)
        else { throw AccountActionProofStore.Failure.invalidProof }
        return value
    }
}
