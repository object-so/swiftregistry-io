import Foundation
import RegistryCore

struct SocialLoginContext: Codable, Sendable {
    let version: Int
    let origin: String
    let revision: String
    let verifier: String
    let nonce: String
    let locale: String
    let returnTo: String?

    enum Failure: Error { case invalid }

    private func validate() throws {
        guard version == 1, origin.utf8.count <= 2048,
              let url = URLComponents(string: origin), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path),
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host ?? "")),
              Checksum.isSHA256Hex(revision), ["ko", "en", "ja"].contains(locale) else { throw Failure.invalid }
        for value in [verifier, nonce] {
            guard (43...128).contains(value.utf8.count), value.utf8.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    || [45, 46, 95, 126].contains($0)
            }) else { throw Failure.invalid }
        }
        _ = try SSOLoginContext.validatedReturn(returnTo)
        if let returnTo, !returnTo.hasPrefix("/\(locale)/") { throw Failure.invalid }
    }

    static func seal(origin: String, revision: String, verifier: String, nonce: String, locale: String, returnTo: String?,
                     tokens: TokenHasher, attemptID: UUID, provider: SocialLoginProvider) throws -> Data {
        let value = Self(version: 1, origin: origin, revision: revision, verifier: verifier, nonce: nonce, locale: locale, returnTo: returnTo)
        try value.validate()
        return try tokens.sealSocialLogin(JSONEncoder().encode(value), attemptID: attemptID, provider: provider)
    }

    static func open(_ encrypted: Data, origin: String, revision: String, tokens: TokenHasher,
                     attemptID: UUID, provider: SocialLoginProvider) throws -> Self {
        guard encrypted.count <= 4096 else { throw Failure.invalid }
        let value = try JSONDecoder().decode(Self.self, from: tokens.openSocialLogin(encrypted, attemptID: attemptID, provider: provider))
        try value.validate()
        guard value.origin == origin, TokenHasher.constantTimeEquals(value.revision, revision) else { throw Failure.invalid }
        return value
    }

    var destination: String { returnTo ?? "/\(locale)/dashboard" }
}
