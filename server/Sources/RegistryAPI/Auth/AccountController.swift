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
        let account = routes.grouped(AccountSecurityBoundary(), SessionGuard(), AccountContextGuard()).grouped("api", "account")
        account.get(use: status)
        account.patch(use: profile)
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
    struct Passkey: Content { let id: UUID; let name: String; let createdAt: Date; let lastUsedAt: Date?; let reauthenticationAllowed: Bool }
    struct Connection: Content { let id: UUID; let provider: SocialLoginProvider; let reauthenticationAllowed: Bool }
    struct SSOConnection: Content { let id: UUID; let organizationName: String?; let reauthenticationAllowed: Bool }
    struct Status: Content {
        let userID: UUID
        let totpEnabled: Bool
        let hasPassword: Bool
        let passkeys: [Passkey]
        let passwordReauthenticationAllowed: Bool
        let ssoEnforced: Bool
        let emergencyMethodsRequired: Bool
        let availableProviders: [SocialLoginProvider]
        let connections: [Connection]
        let ssoConnections: [SSOConnection]
    }

    func status(_ req: Request) async throws -> Response {
        let userID = try OrgController.actor(req).userID
        guard let user = try await User.find(userID, on: req.db) else { throw Abort(.unauthorized) }
        let totp = try await UserTOTP.query(on: req.db).filter(\.$user.$id == userID).first()
        let keys = try await UserPasskey.query(on: req.db).filter(\.$user.$id == userID).sort(\.$createdAt).all()
        let proofStore = try AccountCredentialController.store(req), now = req.application.socialLoginClock()
        let passwordAllowed: Bool
        if let hash = user.passwordHash {
            passwordAllowed = try await proofStore.sourceIsUsable(.password(revision: AccountActionProofStore.passwordRevision(hash, tokens: proofStore.tokens)), user: user, on: req.db, now: now)
        } else { passwordAllowed = false }
        var passkeys: [Passkey] = []
        for key in keys {
            let id = try key.requireID(), source = AccountCredentialSource.passkey(id: id, relyingPartyID: key.relyingPartyID,
                revision: AccountActionProofStore.passkeyRevision(key, tokens: proofStore.tokens))
            passkeys.append(Passkey(id: id, name: key.name, createdAt: key.createdAt, lastUsedAt: key.lastUsedAt,
                reauthenticationAllowed: try await proofStore.sourceIsUsable(source, user: user, on: req.db, now: now)))
        }
        var connections: [Connection] = []
        for identity in try await SocialIdentity.query(on: req.db).filter(\.$user.$id == userID).sort(\.$createdAt).all() {
            let id = try identity.requireID(); var allowed = false
            if let client = req.application.socialLoginClients[identity.provider] {
                allowed = try await proofStore.sourceIsUsable(.social(id: id, provider: identity.provider,
                    revision: AccountActionProofStore.socialRevision(identity, tokens: proofStore.tokens), configurationRevision: client.revision), user: user, on: req.db, now: now)
            }
            connections.append(Connection(id: id, provider: identity.provider, reauthenticationAllowed: allowed))
        }
        let memberships = try await Membership.query(on: req.db).filter(\.$user.$id == userID).all().map { $0.$organization.id }
        let enforced: Bool
        if memberships.isEmpty { enforced = false }
        else {
            enforced = try await OrganizationSSO.query(on: req.db).filter(\.$organization.$id ~~ memberships)
                .filter(\.$enabled == true).filter(\.$enforced == true).count() > 0
        }
        let emergencyMethodsRequired = try await SSOEmergencyPolicy.requiresEmergencyMethods(userID, on: req.db)
        var ssoConnections: [SSOConnection] = []
        for identity in try await SSOIdentity.query(on: req.db).filter(\.$user.$id == userID).all() {
            let id = try identity.requireID(), org = identity.$organization.id
            let organization = try await Organization.query(on: req.db)
                .join(Membership.self, on: \Organization.$id == \Membership.$organization.$id)
                .filter(\.$id == org).filter(Membership.self, \.$user.$id == userID).first()
            var allowed = false
            if let config = try await OrganizationSSO.query(on: req.db).filter(\.$organization.$id == org).first() {
                allowed = try await proofStore.sourceIsUsable(.sso(id: id, organizationID: org,
                    revision: AccountActionProofStore.ssoRevision(identity, tokens: proofStore.tokens), configurationRevision: config.revision), user: user, on: req.db, now: now)
            }
            ssoConnections.append(SSOConnection(id: id, organizationName: organization?.name, reauthenticationAllowed: allowed))
        }
        let response = Response(status: .ok)
        try response.content.encode(Status(userID: userID, totpEnabled: totp?.confirmedAt != nil, hasPassword: user.passwordHash != nil,
            passkeys: passkeys, passwordReauthenticationAllowed: passwordAllowed, ssoEnforced: enforced,
            emergencyMethodsRequired: emergencyMethodsRequired,
            availableProviders: req.application.socialLoginClients.keys.sorted { $0.rawValue < $1.rawValue }, connections: connections, ssoConnections: ssoConnections))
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
