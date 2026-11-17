import Fluent
import Foundation
import RegistryCore
import Vapor

/// Installed with the remaining proof handlers and updated callers; never a password-only fallback.
struct AccountCredentialController: RouteCollection {
    enum Kind: String, Codable, Sendable {
        case link, unlink, setPassword, removePassword, registerPasskey, removePasskey
    }
    struct Intent: Content {
        let id: UUID
        let kind: Kind
        let target: String?
        let locale: String

        func action() throws -> AccountCredentialAction {
            guard ["ko", "en", "ja"].contains(locale) else { throw Abort(.badRequest) }
            switch kind {
            case .link:
                guard let target, let provider = SocialLoginProvider(rawValue: target) else { throw Abort(.badRequest) }
                return .link(provider)
            case .unlink:
                guard let target, let id = UUID(uuidString: target) else { throw Abort(.badRequest) }
                return .unlink(id)
            case .removePasskey:
                guard let target, let id = UUID(uuidString: target) else { throw Abort(.badRequest) }
                return .removePasskey(id)
            case .setPassword:
                guard target == nil else { throw Abort(.badRequest) }
                return .setPassword
            case .removePassword:
                guard target == nil else { throw Abort(.badRequest) }
                return .removePassword
            case .registerPasskey:
                guard target == nil else { throw Abort(.badRequest) }
                return .registerPasskey
            }
        }
    }
    struct PasswordProof: Content, CustomStringConvertible, CustomDebugStringConvertible {
        let intent: Intent
        let currentPassword: String
        let code: String?
        let recoveryCode: String?
        var description: String { "PasswordProof([REDACTED])" }
        var debugDescription: String { description }
    }
    struct Confirmation: Content { let intentID: UUID }
    struct PasswordChange: Content, CustomStringConvertible, CustomDebugStringConvertible {
        let intentID: UUID
        let new: String
        var description: String { "PasswordChange([REDACTED])" }
        var debugDescription: String { description }
    }
    struct Ready: Content { let intentID: UUID; let expiresAt: Date }

    enum Cookie {
        static func proofName(production: Bool) -> String { production ? "__Host-swr_account_proof" : "swr_account_proof" }
        static func bindingName(production: Bool) -> String { production ? "__Host-swr_account_binding" : "swr_account_binding" }
        static func make(_ value: String, expires: Date, production: Bool, now: Date = Date()) -> HTTPCookies.Value {
            .init(string: value, expires: expires, maxAge: max(0, Int(expires.timeIntervalSince(now).rounded(.down))),
                domain: nil, path: "/", isSecure: production, isHTTPOnly: true, sameSite: .lax)
        }
        static func clear(production: Bool) -> HTTPCookies.Value {
            .init(string: "", maxAge: 0, domain: nil, path: "/", isSecure: production, isHTTPOnly: true, sameSite: .lax)
        }
    }

    func boot(routes: any RoutesBuilder) throws {
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard(), AccountContextGuard()).grouped("api", "account")
        account.post("reauth", "status", use: proofStatus)
        account.post("reauth", "password", use: passwordProof)
        account.post("password", use: setPassword)
        account.delete("passkeys", ":passkeyID", use: removePasskey)
        account.delete("password", use: removePassword)
        account.delete("connections", ":identityID", use: unlink)
    }

    static func problem(_ failure: AccountActionProofStore.Failure, path: String) -> RegistryAbort {
        let code: String, title: String, status: Int
        switch failure {
        case .invalidProof: code = "reauthentication-required"; title = "Verify your account again"; status = 403
        case .lastCredential: code = "last-sign-in-method"; title = "Verify another usable sign-in method first"; status = 409
        case .policyDenied: code = "emergency-sign-in-required"; title = "Organization policy requires emergency sign-in methods"; status = 403
        }
        return RegistryAbort(RegistryProblem(type: "https://swiftregistry.io/problems/" + code, title: title, status: status, instance: path))
    }

    static func store(_ req: Request) throws -> AccountActionProofStore {
        let (_, relyingPartyID) = try PasskeyController().configuration(req, registering: true)
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        return AccountActionProofStore(database: try BillingController.database(req), tokens: tokens,
            policy: AccountCredentialPolicy(relyingPartyID: relyingPartyID,
                socialRevisions: req.application.socialLoginClients.mapValues { $0.revision }))
    }

    static func binding(_ req: Request, intentID: UUID, action: AccountCredentialAction,
                        browserToken: String, locale: String) throws -> AccountActionBinding {
        let (origin, _) = try PasskeyController().configuration(req, registering: true)
        guard let tokens = req.application.tokenHasher,
              let session = req.cookies[SessionCookie.name]?.string, (1...256).contains(session.utf8.count),
              (1...256).contains(browserToken.utf8.count) else { throw SessionGuard.unauthorized(req.url.path) }
        return AccountActionBinding(intentID: intentID, action: action, sessionHash: tokens.hash(session),
            bindingHash: tokens.hash(browserToken), origin: origin, locale: locale)
    }

    func proofStatus(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let intent = try req.content.decode(Intent.self), action = try intent.action(), store = try Self.store(req)
        let userID = try OrgController.actor(req).userID, production = req.application.environment == .production
        guard let proof = req.cookies[Cookie.proofName(production: production)]?.string, (1...256).contains(proof.utf8.count),
              let browser = req.cookies[Cookie.bindingName(production: production)]?.string, (1...256).contains(browser.utf8.count)
        else { throw Self.problem(.invalidProof, path: req.url.path) }
        let binding = try Self.binding(req, intentID: intent.id, action: action, browserToken: browser, locale: intent.locale)
        let clock = req.application.socialLoginClock, ready: Ready
        do {
            ready = try await req.db.transaction { tx in
                let user = try await AccountSecurityStore.lockUser(userID, on: tx)
                let checked = try await store.proofContext(token: proof, userID: userID, binding: binding, on: tx, clock: clock)
                guard checked.row.expiresAt > clock(), try await store.sourceIsUsable(checked.context.source, user: user, on: tx, now: clock())
                else { throw AccountActionProofStore.Failure.invalidProof }
                return Ready(intentID: intent.id, expiresAt: min(checked.row.expiresAt, Date(timeIntervalSince1970: Double(checked.context.expiresAt))))
            }
        } catch let failure as AccountActionProofStore.Failure { throw Self.problem(failure, path: req.url.path) }
        let response = Response(status: .ok)
        try response.content.encode(ready)
        return response
    }

    func passwordProof(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(PasswordProof.self), action = try body.intent.action()
        guard (body.code?.utf8.count ?? 0) <= 64, (body.recoveryCode?.utf8.count ?? 0) <= 256 else { throw Abort(.badRequest) }
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        let store = try Self.store(req), userID = try OrgController.actor(req).userID
        let browser = store.tokens.generate()
        let binding = try Self.binding(req, intentID: body.intent.id, action: action, browserToken: browser.plaintext, locale: body.intent.locale)
        let verified: String?
        do {
            verified = try await store.passwordProof(userID: userID, binding: binding, currentPassword: body.currentPassword,
                code: body.code, recoveryCode: body.recoveryCode, passwords: passwords, clock: req.application.socialLoginClock)
        } catch let failure as AccountActionProofStore.Failure { throw Self.problem(failure, path: req.url.path) }
        guard let proof = verified,
              let row = try await AuthenticationChallenge.query(on: req.db).filter(\.$user.$id == userID)
                .filter(\.$tokenHash == store.tokens.hash(proof)).first(), row.expiresAt > req.application.socialLoginClock() else {
            throw Self.problem(.invalidProof, path: req.url.path)
        }
        let response = Response(status: .ok), production = req.application.environment == .production
        try response.content.encode(Ready(intentID: body.intent.id, expiresAt: row.expiresAt))
        response.cookies[Cookie.proofName(production: production)] = Cookie.make(proof, expires: row.expiresAt, production: production, now: req.application.socialLoginClock())
        response.cookies[Cookie.bindingName(production: production)] = Cookie.make(browser.plaintext, expires: row.expiresAt, production: production, now: req.application.socialLoginClock())
        return response
    }

    func removePassword(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Confirmation.self)
        return try await complete(req, intentID: body.intentID, action: .removePassword) { user, tx in
            user.passwordHash = nil
            try await user.update(on: tx)
        }
    }

    func setPassword(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(PasswordChange.self)
        guard PasswordPolicy.isAcceptable(body.new) else { throw Abort(.unprocessableEntity) }
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        let hash = try await passwords.hash(body.new)
        return try await complete(req, intentID: body.intentID, action: .setPassword) { user, tx in
            user.passwordHash = hash
            try await user.update(on: tx)
        }
    }

    func removePasskey(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let raw = req.parameters.get("passkeyID"), let id = UUID(uuidString: raw) else { throw Abort(.notFound) }
        let body = try req.content.decode(Confirmation.self)
        return try await complete(req, intentID: body.intentID, action: .removePasskey(id)) { user, tx in
            let userID = try user.requireID()
            guard let key = try await UserPasskey.find(id, on: tx), key.$user.id == userID else { throw Abort(.notFound) }
            try await key.delete(on: tx)
        }
    }

    func unlink(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let raw = req.parameters.get("identityID"), let id = UUID(uuidString: raw) else { throw Abort(.notFound) }
        let body = try req.content.decode(Confirmation.self)
        return try await complete(req, intentID: body.intentID, action: .unlink(id)) { _, tx in
            guard let row = try await SocialIdentity.find(id, on: tx) else { throw Abort(.notFound) }
            try await row.delete(on: tx)
        }
    }

    func complete(_ req: Request, intentID: UUID, action: AccountCredentialAction,
                  mutate: @escaping @Sendable (User, any Database) async throws -> Void) async throws -> Response {
        let store = try Self.store(req), production = req.application.environment == .production
        guard let proof = req.cookies[Cookie.proofName(production: production)]?.string,
              let browser = req.cookies[Cookie.bindingName(production: production)]?.string else {
            throw Self.problem(.invalidProof, path: req.url.path)
        }
        let binding = try Self.binding(req, intentID: intentID, action: action, browserToken: browser, locale: "ko")
        let generated = store.tokens.generate(), expires = req.application.socialLoginClock().addingTimeInterval(SessionCookie.ttl)
        let result: AccountActionProofStore.Completion<Bool>
        do {
            result = try await store.withProof(token: proof, userID: OrgController.actor(req).userID,
                binding: binding, newSessionHash: generated.hash, clock: req.application.socialLoginClock) { user, tx in
                try await mutate(user, tx)
                return true
            }
        } catch let failure as AccountActionProofStore.Failure { throw Self.problem(failure, path: req.url.path) }
        let response = try AuthController.sessionResponse(req, actor: result.actor, token: generated.plaintext, expires: expires)
        response.status = .noContent; response.body = .empty
        response.cookies[Cookie.proofName(production: production)] = Cookie.clear(production: production)
        response.cookies[Cookie.bindingName(production: production)] = Cookie.clear(production: production)
        return response
    }
}
