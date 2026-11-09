import Foundation
import RegistryCore

/// Stored inside the existing organization-bound encrypted, expiring SSO attempt.
struct SSOLoginContext: Codable, Sendable {
    let version: Int
    let protocolName: String
    let origin: String?
    let verifier: String
    let returnTo: String?
    let locale: String?

    enum Failure: Error { case invalid }

    static func validatedReturn(_ value: String?) throws -> String? {
        guard let value else { return nil }
        let prefixes = ["/ko/invite#token=", "/en/invite#token=", "/ja/invite#token="]
        guard let prefix = prefixes.first(where: { value.hasPrefix($0) }) else { throw Failure.invalid }
        let token = value.dropFirst(prefix.count)
        guard (1...256).contains(token.utf8.count), token.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { throw Failure.invalid }
        return value
    }

    static func validatedLocale(_ value: String?) throws -> String? {
        guard let value else { return nil }
        guard ["ko", "en", "ja"].contains(value) else { throw Failure.invalid }
        return value
    }

    static func destination(returnTo: String?, locale: String?) throws -> String {
        let preferred = try validatedLocale(locale)
        return try validatedReturn(returnTo) ?? preferred.map { "/\($0)/dashboard" } ?? "/dashboard"
    }

    private static func validateVerifier(_ value: String, protocolName: String) throws {
        if protocolName == "saml" {
            guard value == "saml" else { throw Failure.invalid }
        } else {
            guard protocolName == "oidc", (43...128).contains(value.utf8.count), value.utf8.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    || [45, 46, 95, 126].contains($0)
            }) else { throw Failure.invalid }
        }
    }

    static func seal(verifier: String, protocolName: String, origin: String, returnTo: String?, locale: String?,
                     tokens: TokenHasher, organizationID: UUID) throws -> Data {
        guard !origin.isEmpty else { throw Failure.invalid }
        try validateVerifier(verifier, protocolName: protocolName)
        let value = Self(version: 1, protocolName: protocolName, origin: origin, verifier: verifier,
            returnTo: try validatedReturn(returnTo), locale: try validatedLocale(locale))
        return try tokens.sealSSO(JSONEncoder().encode(value), organizationID: organizationID)
    }

    static func open(_ encrypted: Data, protocolName: String, origin: String,
                     tokens: TokenHasher, organizationID: UUID) throws -> Self {
        guard !origin.isEmpty else { throw Failure.invalid }
        let clear = try tokens.openSSO(encrypted, organizationID: organizationID)
        let value: Self
        if clear.first == UInt8(ascii: "{") {
            value = try JSONDecoder().decode(Self.self, from: clear)
            guard value.version == 1, value.protocolName == protocolName, value.origin == origin else { throw Failure.invalid }
            _ = try validatedReturn(value.returnTo)
            _ = try validatedLocale(value.locale)
        } else {
            // Pre-upgrade attempts have no recorded origin or return path; existing callback checks still apply.
            value = Self(version: 0, protocolName: protocolName, origin: nil,
                verifier: String(decoding: clear, as: UTF8.self), returnTo: nil, locale: nil)
        }
        try validateVerifier(value.verifier, protocolName: protocolName)
        return value
    }
}
