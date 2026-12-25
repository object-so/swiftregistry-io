import Foundation
import RegistryCore

enum AccountActionDeliveryError: Error, Equatable, Sendable {
    case invalidOrigin, invalidLocale, invalidToken, persistenceFailed, sendFailed, cleanupFailed
}

struct AccountActionLinks: Sendable {
    private let origin: String

    init(appOrigin: String, production: Bool = true) throws {
        do { origin = try RegistryBaseURL.validated(appOrigin, requireHTTPS: production) }
        catch { throw AccountActionDeliveryError.invalidOrigin }
        if URL(string: origin)?.scheme == "http" {
            guard let host = URL(string: origin)?.host?.lowercased(), ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
            else { throw AccountActionDeliveryError.invalidOrigin }
        }
    }

    func url(purpose: AccountActionPurpose, locale: String, token: String) throws -> URL {
        guard ["ko", "en", "ja"].contains(locale) else { throw AccountActionDeliveryError.invalidLocale }
        guard !token.isEmpty, token.utf8.count <= 256,
              token.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
        else { throw AccountActionDeliveryError.invalidToken }
        var components = URLComponents(string: origin)
        components?.path = "/" + locale + (purpose == .passwordReset ? "/reset-password" : "/verify-email")
        components?.fragment = "token=" + token
        guard let url = components?.url else { throw AccountActionDeliveryError.invalidOrigin }
        return url
    }
}

struct AccountActionMessage: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let recipient: String
    let purpose: AccountActionPurpose
    let locale: String
    let link: URL
    var description: String { "AccountActionMessage([REDACTED])" }
    var debugDescription: String { description }
}

/// One delivery attempt after admission; no queue policy or application activation is implied.
struct AccountActionDelivery: Sendable {
    let actions: FluentAccountActionStore
    let tokens: TokenHasher
    let links: AccountActionLinks
    let send: @Sendable (AccountActionMessage) async throws -> Void

    struct Issued: Sendable {
        let message: AccountActionMessage
        let tokenHash: String
    }

    func deliver(userID: UUID, email: String, purpose: AccountActionPurpose, locale: String) async throws {
        try await dispatch(issue(userID: userID, email: email, purpose: purpose, locale: locale, using: actions))
    }

    func issue(userID: UUID, email: String, purpose: AccountActionPurpose, locale: String,
               using store: FluentAccountActionStore) async throws -> Issued {
        let token = tokens.generate()
        let link = try links.url(purpose: purpose, locale: locale, token: token.plaintext)
        do { try await store.issue(userID: userID, purpose: purpose, tokenHash: token.hash, targetEmail: email) }
        catch { throw AccountActionDeliveryError.persistenceFailed }
        return Issued(message: .init(recipient: email, purpose: purpose, locale: locale, link: link), tokenHash: token.hash)
    }

    func dispatch(_ issued: Issued) async throws {
        do { try await send(issued.message) }
        catch {
            do { try await actions.invalidateIssuedToken(tokenHash: issued.tokenHash) }
            catch { throw AccountActionDeliveryError.cleanupFailed }
            throw AccountActionDeliveryError.sendFailed
        }
    }
}
