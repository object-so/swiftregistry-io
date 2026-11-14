import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct SocialLoginController: RouteCollection {
    struct Providers: Content { let providers: [String] }
    struct Start: Content { let locale: String; let returnTo: String? }
    struct Authorization: Content { let authorizationURL: String }
    private enum Completion: Sendable { case denied, session(AuthenticatedActor), pending(String) }

    func boot(routes: any RoutesBuilder) throws {
        let auth = routes.grouped(AccountSecurityBoundary()).grouped("api", "auth", "social")
        auth.get("providers", use: providers)
        auth.grouped(DashboardCSRFGuard()).on(.POST, ":provider", "start", body: .collect(maxSize: "4kb"), use: start)
        auth.get(":provider", "callback", use: callback)
    }

    private func origin(_ req: Request) throws -> String {
        // A retiring host may recover existing credentials, but cannot start a new social login.
        try PasskeyController().configuration(req, registering: true).0
    }
    private func cookieName(_ req: Request) -> String {
        req.application.environment == .production ? "__Host-swr_social" : "swr_social"
    }
    private func cookie(_ req: Request, value: String, clear: Bool = false) -> HTTPCookies.Value {
        .init(string: value, maxAge: clear ? 0 : 600, path: "/", isSecure: req.application.environment == .production, isHTTPOnly: true, sameSite: .lax)
    }
    private func callbackURI(origin: String, provider: SocialLoginProvider) -> String {
        origin + "/api/auth/social/\(provider.rawValue)/callback"
    }

    func providers(_ req: Request) throws -> Response {
        let clients = req.application.socialLoginClients
        if !clients.isEmpty { _ = try origin(req) }
        let response = Response(status: .ok)
        try response.content.encode(Providers(providers: clients.keys.map(\.rawValue).sorted()))
        return response
    }

    func start(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let raw = req.parameters.get("provider"), let provider = SocialLoginProvider(rawValue: raw),
              let client = req.application.socialLoginClients[provider], let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        let selectedOrigin = try origin(req), body = try req.content.decode(Start.self)
        let state = tokens.generate(), binding = tokens.generate(), id = UUID()
        let verifier = tokens.generate().plaintext, nonce = tokens.generate().plaintext
        let context: Data
        do {
            context = try SocialLoginContext.seal(origin: selectedOrigin, revision: client.revision, verifier: verifier, nonce: nonce,
                locale: body.locale, returnTo: body.returnTo, tokens: tokens, attemptID: id, provider: provider)
        } catch is SocialLoginContext.Failure { throw Abort(.unprocessableEntity) }
        catch is SSOLoginContext.Failure { throw Abort(.unprocessableEntity) }
        let row = SocialLoginAttempt()
        row.id = id; row.provider = provider; row.stateHash = state.hash; row.bindingHash = binding.hash
        row.context = context; row.expiresAt = req.application.socialLoginClock().addingTimeInterval(600)
        let db = try BillingController.database(req)
        try await SocialLoginAttempt.query(on: db).filter(\.$expiresAt < req.application.socialLoginClock()).delete()
        try await row.create(on: db)
        var parameters = ["client_id": client.clientID, "redirect_uri": callbackURI(origin: selectedOrigin, provider: provider),
                          "response_type": "code", "scope": provider.scope, "state": state.plaintext,
                          "code_challenge": OIDCIdentity.challenge(verifier), "code_challenge_method": "S256"]
        if provider == .google { parameters["nonce"] = nonce }
        var url = URLComponents(string: provider.authorizationEndpoint)!
        url.queryItems = parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let authorizationURL = url.string else { throw Abort(.internalServerError) }
        let response = Response(status: .ok)
        try response.content.encode(Authorization(authorizationURL: authorizationURL))
        response.cookies[cookieName(req)] = cookie(req, value: binding.plaintext)
        return response
    }

    private func failed(_ req: Request, origin: String, locale: String, reason: String = "failed") -> Response {
        let response = req.redirect(to: origin + "/\(locale)/login?social=\(reason)", redirectType: .normal)
        response.cookies[cookieName(req)] = cookie(req, value: "", clear: true)
        return response
    }

    func callback(_ req: Request) async throws -> Response {
        let selectedOrigin = try origin(req)
        let preferred = req.headers.first(name: .acceptLanguage)?.prefix(2).lowercased() ?? "ko"
        var locale = ["ko", "en", "ja"].contains(preferred) ? preferred : "ko"
        guard let raw = req.parameters.get("provider"), let provider = SocialLoginProvider(rawValue: raw),
              let client = req.application.socialLoginClients[provider], let tokens = req.application.tokenHasher else {
            return failed(req, origin: selectedOrigin, locale: locale)
        }
        let db = try BillingController.database(req)
        do {
            let items = URLComponents(string: req.url.string)?.queryItems ?? []
            func single(_ name: String) -> String? {
                let matches = items.filter { $0.name == name }
                return matches.count == 1 ? matches[0].value : nil
            }
            guard let state = single("state"), !state.isEmpty, state.utf8.count <= 256,
                  let binding = req.cookies[cookieName(req)]?.string, (1...256).contains(binding.utf8.count),
                  items.filter({ $0.name == "code" }).count <= 1, items.filter({ $0.name == "error" }).count <= 1 else { throw Abort(.unauthorized) }
            let code = single("code"), error = single("error")
            guard (code == nil) != (error == nil), (code?.utf8.count ?? 0) <= 8192,
                  (error?.utf8.count ?? 0) <= 256, code != "", error != "" else { throw Abort(.unauthorized) }
            // Commit consumption before the provider request, so errors cannot revive a code/state pair.
            let attempt: SocialLoginAttempt? = try await db.transaction { tx in
                guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
                let hash = tokens.hash(state)
                try await sql.raw("SELECT id FROM social_login_attempts WHERE state_hash = \(bind: hash) FOR UPDATE").run()
                guard let row = try await SocialLoginAttempt.query(on: tx).filter(\.$stateHash == hash).first(), row.provider == provider,
                      TokenHasher.constantTimeEquals(row.bindingHash, tokens.hash(binding)) else { return nil }
                try await row.delete(on: tx)
                return row
            }
            guard let attempt else { throw Abort(.unauthorized) }
            let context = try SocialLoginContext.open(attempt.context, origin: selectedOrigin, revision: client.revision,
                tokens: tokens, attemptID: attempt.requireID(), provider: provider)
            locale = context.locale
            guard attempt.expiresAt > req.application.socialLoginClock() else { throw Abort(.unauthorized) }
            if let error {
                try await denial(provider, on: db)
                return failed(req, origin: selectedOrigin, locale: locale, reason: error == "access_denied" ? "canceled" : "failed")
            }
            guard let code else { throw Abort(.unauthorized) }
            let identity = try await identity(req, client: client, code: code, context: context)
            let generated = tokens.generate(), expires = Date().addingTimeInterval(SessionCookie.ttl)
            let completion = try await db.transaction { tx -> Completion in
                guard attempt.expiresAt > req.application.socialLoginClock(),
                      req.application.socialLoginClients[provider]?.revision == client.revision else { throw Abort(.unauthorized) }
                let user: User
                if let linked = try await SocialIdentity.query(on: tx).filter(\.$provider == provider)
                    .filter(\.$issuer == provider.issuer).filter(\.$subject == identity.sub).first() {
                    user = try await AccountSecurityStore.lockUser(linked.$user.id, on: tx)
                    guard let current = try await SocialIdentity.find(linked.id, on: tx), current.$user.id == (try user.requireID()),
                          current.provider == provider, current.issuer == provider.issuer, current.subject == identity.sub else { throw Abort(.unauthorized) }
                } else {
                    guard AuthController.signupEnabled(production: req.application.environment == .production, setting: Environment.get("SIGNUP_ENABLED")),
                          try await User.query(on: tx).filter(\.$email == identity.email).first() == nil else {
                        try await denial(provider, on: tx); return .denied
                    }
                    user = User(email: identity.email, name: AuthController.resolveName(nil, email: identity.email))
                    try await user.create(on: tx)
                    try await SocialIdentity(provider: provider, subject: identity.sub, userID: user.requireID()).create(on: tx)
                    try await AccountSecurityStore.audit("auth.social.signup", user: user, on: tx)
                }
                guard !(try await SSOLoginPolicy.emergencyOwner(user.requireID(), on: tx)) else {
                    try await denial(provider, on: tx); return .denied
                }
                guard attempt.expiresAt > req.application.socialLoginClock(),
                      req.application.socialLoginClients[provider]?.revision == client.revision else { throw Abort(.unauthorized) }
                if try await UserTOTP.query(on: tx).filter(\.$user.$id == user.requireID()).filter(\.$confirmedAt != nil).first() != nil {
                    return .pending(try await AccountSecurityStore.pendingTOTP(user: user, social: true, tokens: tokens, on: tx))
                }
                return .session(try await AccountSecurityStore.issue(.init(userID: user.requireID(), tokenHash: generated.hash, expiresAt: expires), user: user, on: tx))
            }
            let response: Response
            switch completion {
            case .denied: return failed(req, origin: selectedOrigin, locale: locale)
            case let .pending(token):
                var url = URLComponents(string: selectedOrigin + "/\(locale)/login")!
                url.queryItems = [URLQueryItem(name: "social", value: "totp")]
                if let target = context.returnTo, let parts = URLComponents(string: target) {
                    url.queryItems?.append(URLQueryItem(name: "next", value: parts.path)); url.fragment = parts.fragment
                }
                response = req.redirect(to: url.string!, redirectType: .normal)
                response.cookies[SessionCookie.name] = SessionCookie.cleared(secure: req.application.environment == .production)
                response.cookies["swr_2fa"] = AccountController.pendingCookie(token, secure: req.application.environment == .production)
            case let .session(actor):
                response = try AuthController.sessionResponse(req, actor: actor, token: generated.plaintext, expires: expires)
                response.status = .seeOther; response.body = .empty
                response.headers.replaceOrAdd(name: .location, value: selectedOrigin + context.destination)
            }
            response.cookies[cookieName(req)] = cookie(req, value: "", clear: true)
            return response
        } catch {
            try await denial(provider, on: db)
            return failed(req, origin: selectedOrigin, locale: locale)
        }
    }

    private func denial(_ provider: SocialLoginProvider, on db: any Database) async throws {
        try await AuditEvent(action: "auth.social.login.failed", subject: provider.rawValue, outcome: .denied).create(on: db)
    }

    private func identity(_ req: Request, client: SocialLoginClient, code: String, context: SocialLoginContext) async throws -> (email: String, sub: String) {
        let transport = req.application.socialLoginTransport
        let form = ["grant_type": "authorization_code", "client_id": client.clientID, "client_secret": client.secret,
                    "code": code, "redirect_uri": callbackURI(origin: context.origin, provider: client.provider), "code_verifier": context.verifier]
        let body = try await transport.send(client.provider.tokenEndpoint, form, nil)
        if client.provider == .github {
            struct Token: Decodable { let access_token: String; let token_type: String }
            let token = try JSONDecoder().decode(Token.self, from: body)
            guard token.token_type.lowercased() == "bearer", !token.access_token.isEmpty, token.access_token.utf8.count <= 8192,
                  token.access_token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Abort(.unauthorized) }
            let authorization = "Bearer " + token.access_token
            async let profile = transport.send("https://api.github.com/user", nil, authorization)
            async let emails = transport.send("https://api.github.com/user/emails?per_page=100", nil, authorization)
            return try await GitHubIdentity.profile(profile, emails: emails)
        }
        struct Token: Decodable { let id_token: String }
        let token = try JSONDecoder().decode(Token.self, from: body)
        let keys = try JSONDecoder().decode(OIDCJWKS.self, from: await transport.send("https://www.googleapis.com/oauth2/v3/certs", nil, nil))
        return try GoogleIdentity.verify(token.id_token, keys: keys.keys, clientID: client.clientID, nonce: context.nonce, now: req.application.socialLoginClock())
    }
}

private struct SocialLoginClockKey: StorageKey { typealias Value = @Sendable () -> Date }
extension Application {
    var socialLoginClock: @Sendable () -> Date {
        get { storage[SocialLoginClockKey.self] ?? { Date() } }
        set { storage[SocialLoginClockKey.self] = newValue }
    }
}
