import Fluent
import Foundation
import RegistryCore
import Vapor

private struct AccountSecurityFactoryKey: StorageKey { typealias Value = @Sendable (Request) -> AccountSecurityStore }
extension Application {
    var accountSecurityFactory: (@Sendable (Request) -> AccountSecurityStore)? {
        get { storage[AccountSecurityFactoryKey.self] }
        set { storage[AccountSecurityFactoryKey.self] = newValue }
    }
}
extension Request {
    var accountSecurity: AccountSecurityStore? { application.accountSecurityFactory?(self) }
}

struct AccountController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard()).grouped("api", "account")
        account.get(use: status)
        account.patch(use: profile)
        account.post("password", use: password)
        account.delete(use: delete)
        account.post("totp", "setup", use: setup)
        account.post("totp", "confirm", use: confirm)
        account.delete("totp", use: disable)
    }
    struct Profile: Content { let name: String }
    struct Password: Content { let current: String; let new: String }
    struct Delete: Content { let password: String }
    struct Code: Content { let code: String; let currentPassword: String? }
    struct Reauthentication: Content { let currentPassword: String? }
    struct Disable: Content { let password: String; let code: String }
    struct PendingCode: Content { let code: String?; let recoveryCode: String? }
    struct Setup: Content { let otpauthURI: String }
    struct Confirmed: Content { let recoveryCodes: [String] }
    struct Passkey: Content { let id: UUID; let name: String; let createdAt: Date; let lastUsedAt: Date? }
    struct Status: Content { let totpEnabled: Bool; let hasPassword: Bool; let passkeys: [Passkey] }

    func status(_ req: Request) async throws -> Response {
        let userID = try OrgController.actor(req).userID
        guard let user = try await User.find(userID, on: req.db) else { throw Abort(.unauthorized) }
        let totp = try await UserTOTP.query(on: req.db).filter(\.$user.$id == userID).first()
        let keys = try await UserPasskey.query(on: req.db).filter(\.$user.$id == userID).sort(\.$createdAt).all()
        let response = Response(status: .ok)
        try response.content.encode(Status(totpEnabled: totp?.confirmedAt != nil, hasPassword: user.passwordHash != nil,
            passkeys: try keys.map { try Passkey(id: $0.requireID(), name: $0.name, createdAt: $0.createdAt, lastUsedAt: $0.lastUsedAt) }))
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }
    func profile(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Profile.self)
        let name = body.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw Abort(.unprocessableEntity) }
        let id = try OrgController.actor(req).userID
        try await req.db.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(id, on: tx)
            user.name = name
            try await user.update(on: tx)
            try await AccountSecurityStore.audit("account.profile.updated", user: user, on: tx)
        }
        return .noContent
    }
    func password(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Password.self)
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        let security = try store(req)
        try await security.changePassword(userID: OrgController.actor(req).userID, current: body.current, new: body.new,
            keepSessionHash: req.cookies[SessionCookie.name].map { security.tokens.hash($0.string) }, passwords: passwords)
        return .noContent
    }
    func delete(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Delete.self)
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        try await store(req).deleteAccount(userID: OrgController.actor(req).userID, password: body.password, passwords: passwords)
        return try await AuthController().logout(req)
    }
    func setup(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Reauthentication.self)
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        let uri = try await store(req).setup(userID: OrgController.actor(req).userID, currentPassword: body.currentPassword, passwords: passwords)
        let response = Response(status: .ok)
        try response.content.encode(Setup(otpauthURI: uri))
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }
    func confirm(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Code.self)
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        let codes = try await store(req).confirm(userID: OrgController.actor(req).userID, code: body.code, currentPassword: body.currentPassword, passwords: passwords)
        await Self.securityNotice(req)
        let response = try await AuthController().logout(req)
        response.status = .ok
        try response.content.encode(Confirmed(recoveryCodes: codes))
        return response
    }
    func disable(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Disable.self)
        guard let passwords = req.passwordHasher else { throw Abort(.serviceUnavailable) }
        try await store(req).disable(userID: OrgController.actor(req).userID, password: body.password, code: body.code, passwords: passwords)
        return .noContent
    }
    func loginTOTP(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(PendingCode.self)
        let security = try store(req)
        let generated = security.tokens.generate()
        guard let token = req.cookies["swr_2fa"]?.string, token.utf8.count <= 256 else {
            try await AccountSecurityStore.deniedLogin(email: "", ip: AuthGuard.clientIP(req), on: req.db)
            throw Abort(.unauthorized)
        }
        guard let actor = try await security.finishPending(token: token, code: body.code, recoveryCode: body.recoveryCode, sessionHash: generated.hash, ip: AuthGuard.clientIP(req))
        else { throw Abort(.unauthorized) }
        return try AuthController.sessionResponse(req, actor: actor, token: generated.plaintext, expires: Date().addingTimeInterval(SessionCookie.ttl))
    }
    static func securityNotice(_ req: Request) async {
        guard let sender = req.application.invitationMailSender,
              let actor = req.authenticatedActor else { return }
        do { try await sender.send(to: actor.email, subject: "[Swift Registry] 새 보안 수단이 추가되었습니다",
                                   text: "새 보안 수단이 추가되었습니다. 본인이 등록하지 않았다면 계정 보안 설정을 확인하세요.") }
        catch { req.logger.warning("Account security notification delivery failed") }
    }
    func store(_ req: Request) throws -> AccountSecurityStore {
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        return AccountSecurityStore(database: req.db, tokens: tokens)
    }
    static func pendingCookie(_ token: String, secure: Bool, clear: Bool = false) -> HTTPCookies.Value {
        .init(string: token, maxAge: clear ? 0 : 300, path: "/", isSecure: secure, isHTTPOnly: true, sameSite: .lax)
    }
}
