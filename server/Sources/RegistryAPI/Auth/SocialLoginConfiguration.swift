import Foundation
import RegistryCore
import Vapor

struct SocialLoginClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let provider: SocialLoginProvider
    let clientID: String
    let secret: String
    let revision: String
    var description: String { "SocialLoginClient([REDACTED])" }
    var debugDescription: String { description }

    enum Failure: Error { case invalidConfiguration }

    init(provider: SocialLoginProvider, clientID: String, secret: String, tokens: TokenHasher) throws {
        guard !clientID.isEmpty, clientID.utf8.count <= 256, secret.utf8.count <= 8192, !secret.isEmpty,
              clientID.utf8.allSatisfy({ (33...126).contains($0) }),
              secret.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Failure.invalidConfiguration }
        self.provider = provider; self.clientID = clientID; self.secret = secret
        revision = tokens.hash("social-client:\(provider.rawValue):\(clientID.utf8.count):\(clientID):\(secret)")
    }

    static func configured(environment: [String: String], tokens: TokenHasher?) throws -> [SocialLoginProvider: Self] {
        var result: [SocialLoginProvider: Self] = [:]
        for provider in SocialLoginProvider.allCases {
            let prefix = "SOCIAL_" + provider.rawValue.uppercased()
            let enabled = environment[prefix + "_ENABLED"]
            guard enabled == nil || ["true", "false"].contains(enabled) else { throw Failure.invalidConfiguration }
            guard enabled == "true" else { continue }
            guard let tokens, let id = environment[prefix + "_CLIENT_ID"],
                  let secret = try secretEnv(prefix + "_CLIENT_SECRET", environment: environment) else { throw Failure.invalidConfiguration }
            result[provider] = try Self(provider: provider, clientID: id, secret: secret, tokens: tokens)
        }
        return result
    }
}

extension SocialLoginProvider {
    var authorizationEndpoint: String {
        self == .github ? "https://github.com/login/oauth/authorize" : "https://accounts.google.com/o/oauth2/v2/auth"
    }
    var tokenEndpoint: String {
        self == .github ? "https://github.com/login/oauth/access_token" : "https://oauth2.googleapis.com/token"
    }
    var scope: String { self == .github ? "read:user user:email" : "openid email" }
}

private struct SocialLoginClientsKey: StorageKey { typealias Value = [SocialLoginProvider: SocialLoginClient] }
private struct SocialLoginTransportKey: StorageKey { typealias Value = OIDCTransport }

extension Application {
    var socialLoginClients: [SocialLoginProvider: SocialLoginClient] {
        get { storage[SocialLoginClientsKey.self] ?? [:] }
        set { storage[SocialLoginClientsKey.self] = newValue }
    }
    var socialLoginTransport: OIDCTransport {
        get {
            storage[SocialLoginTransportKey.self] ?? .live(
                allowedAuthorities: ["github.com:443", "api.github.com:443", "accounts.google.com:443", "oauth2.googleapis.com:443", "www.googleapis.com:443"],
                additionalHeaders: ["Accept": "application/json", "User-Agent": "SwiftRegistry"],
                resolve: JFrogConnectionProbe.live(self).resolve)
        }
        set { storage[SocialLoginTransportKey.self] = newValue }
    }
}

func configureSocialLogin(_ app: Application) throws {
    let clients = try SocialLoginClient.configured(environment: ProcessInfo.processInfo.environment, tokens: app.tokenHasher)
    guard clients.isEmpty || app.dashboardOrigins != nil else { throw SocialLoginClient.Failure.invalidConfiguration }
    app.socialLoginClients = clients
}
