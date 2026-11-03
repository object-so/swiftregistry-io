import RegistryCore
import Vapor

/// Install only after sender, trusted origin, persistence and admission privacy are verified.
protocol AccountRecoveryServing: Sendable {
    // Admission must not perform account lookup or wait for delivery on the HTTP request path.
    func requestPasswordReset(email: String) throws
    func requestEmailVerification(userID: UUID) throws
    func resetPassword(token: String, newPassword: String, clientIP: String?) async throws
    func verifyEmail(token: String, clientIP: String?) async throws
    func emailVerificationStatus(userID: UUID) async throws -> AccountEmailVerificationStatus?
}

struct AccountRecoveryFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any AccountRecoveryServing
}

extension Application {
    var accountRecoveryAvailable: Bool { accountRecoveryFactory != nil && tokenHasher != nil && sessionStoreFactory != nil }

    var accountRecoveryFactory: (@Sendable (Request) -> any AccountRecoveryServing)? {
        get { storage[AccountRecoveryFactoryKey.self] }
        set { storage[AccountRecoveryFactoryKey.self] = newValue }
    }
}

private struct AccountRecoveryServiceKey: StorageKey {
    typealias Value = any AccountRecoveryServing
}

/// The availability gate precedes session/CSRF/body validation; errors never report service payloads.
private struct AccountRecoveryBoundary: AsyncMiddleware {
    var confirmationOnly = false
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response: Response
        do {
            if request.application.accountRecoveryAvailable, let factory = request.application.accountRecoveryFactory {
                request.storage[AccountRecoveryServiceKey.self] = factory(request)
            } else if confirmationOnly, let tokens = request.application.tokenHasher,
                      let passwords = request.application.passwordHasher,
                      request.application.sessionStoreFactory != nil,
                      // DB가 없는 구성에서 request.db에 접근하면 프로세스가 종료된다. 없으면 닫힌 상태로 둔다.
                      !request.application.databases.ids().isEmpty {
                request.storage[AccountRecoveryServiceKey.self] = FluentAccountRecoveryService(
                    actions: .init(database: request.db), tokens: tokens, passwords: passwords,
                    admit: { _ in throw Abort(.serviceUnavailable) })
            } else { throw Abort(.serviceUnavailable) }
            response = try await next.respond(to: request)
        } catch {
            let status: HTTPResponseStatus
            switch error {
            case AccountActionStoreError.invalidToken, AccountActionStoreError.invalidPassword: status = .unprocessableEntity
            case is AccountActionStoreError: status = .internalServerError
            case let abort as any AbortError: status = abort.status
            default: status = .internalServerError
            }
            // Service errors can contain email, token, password or transport credentials.
            if status.code >= 500 { request.logger.error("Account recovery request unavailable") }
            response = ProblemErrorMiddleware.makeResponse(.init(title: status.reasonPhrase, status: Int(status.code), instance: request.url.path))
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: .vary, value: "Cookie")
        return response
    }
}

struct AccountRecoveryController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let auth = routes.grouped("api", "auth")
        auth.get("capabilities") { req throws -> Response in
            let enabled = req.application.accountRecoveryAvailable
            let response = Response(status: .ok)
            try response.content.encode(AccountRecoveryCapabilities(passwordReset: enabled, emailVerification: enabled,
                passwordResetConfirmation: enabled || (req.application.tokenHasher != nil && req.application.passwordHasher != nil && req.application.sessionStoreFactory != nil)))
            response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
            return response
        }
        let recovery = auth.grouped(AccountRecoveryBoundary())
        recovery.grouped(SessionGuard()).get("email-verification", use: status)
        let post = recovery.grouped(DashboardCSRFGuard())
        post.post("password-reset", "request", use: requestReset)
        auth.grouped(AccountRecoveryBoundary(confirmationOnly: true)).grouped(DashboardCSRFGuard())
            .post("password-reset", "confirm", use: confirmReset)
        post.grouped(SessionGuard()).post("email-verification", "request", use: requestVerification)
        post.post("email-verification", "confirm", use: confirmVerification)
    }

    private func service(_ req: Request) throws -> any AccountRecoveryServing {
        guard let service = req.storage[AccountRecoveryServiceKey.self] else { throw Abort(.serviceUnavailable) }
        return service
    }

    private func decode<T: Decodable>(_ type: T.Type, from req: Request) throws -> T {
        try AuthController.requireJSON(req)
        do { return try req.content.decode(type) }
        catch { throw Abort(.badRequest) }
    }

    func requestReset(_ req: Request) throws -> Response {
        let body = try decode(PasswordResetRequest.self, from: req)
        let email = EmailNormalization.normalize(body.email)
        guard EmailNormalization.isValid(email) else { throw Abort(.unprocessableEntity) }
        try service(req).requestPasswordReset(email: email)
        return Response(status: .accepted)
    }

    func requestVerification(_ req: Request) throws -> Response {
        // Decode even the empty body contract; caller-provided email/user IDs are never used.
        _ = try decode(EmailVerificationRequest.self, from: req)
        guard let actor = req.authenticatedActor else { throw Abort(.unauthorized) }
        try service(req).requestEmailVerification(userID: actor.userID)
        return Response(status: .accepted)
    }

    func confirmReset(_ req: Request) async throws -> Response {
        let body = try decode(PasswordResetConfirm.self, from: req)
        guard !body.token.isEmpty, body.token.utf8.count <= 256, PasswordPolicy.isAcceptable(body.newPassword) else { throw Abort(.unprocessableEntity) }
        try await service(req).resetPassword(token: body.token, newPassword: body.newPassword, clientIP: AuthGuard.clientIP(req))
        let response = Response(status: .noContent)
        let production = req.application.environment == .production
        response.cookies[SessionCookie.name] = SessionCookie.cleared(secure: production)
        response.cookies[DashboardCSRF.cookieName(production: production)] = DashboardCSRF.cookie(token: "", production: production, clear: true)
        return response
    }

    func confirmVerification(_ req: Request) async throws -> Response {
        let body = try decode(EmailVerificationConfirm.self, from: req)
        guard !body.token.isEmpty, body.token.utf8.count <= 256 else { throw Abort(.unprocessableEntity) }
        try await service(req).verifyEmail(token: body.token, clientIP: AuthGuard.clientIP(req))
        return Response(status: .noContent)
    }

    func status(_ req: Request) async throws -> Response {
        guard let actor = req.authenticatedActor,
              let status = try await service(req).emailVerificationStatus(userID: actor.userID)
        else { throw Abort(.unauthorized) }
        let response = Response(status: .ok)
        try response.content.encode(status)
        return response
    }
}

struct AccountRecoveryCapabilities: Content {
    let passwordReset: Bool
    let emailVerification: Bool
    let passwordResetConfirmation: Bool
}

struct PasswordResetRequest: Content { let email: String }
struct PasswordResetConfirm: Content { let token: String; let newPassword: String }
struct EmailVerificationRequest: Content {}
struct EmailVerificationConfirm: Content { let token: String }
extension AccountEmailVerificationStatus: Content {}
