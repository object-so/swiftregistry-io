import XCTVapor
import RegistryCore
@testable import RegistryAPI

final class AccountRecoveryRouteTests: XCTestCase {
    final class Service: AccountRecoveryServing, @unchecked Sendable {
        enum Mode: Sendable { case success, invalid, failure }
        let mode: Mode
        private let lock = NSLock()
        private var events: [String] = []
        let userID: UUID
        let verifiedAt: Date?
        init(mode: Mode = .success, userID: UUID = UUID(), verifiedAt: Date? = nil) {
            self.mode = mode; self.userID = userID; self.verifiedAt = verifiedAt
        }
        var calls: [String] { lock.withLock { events } }
        private func record(_ value: String) { lock.withLock { events.append(value) } }
        private func check() throws {
            if mode == .invalid { throw AccountActionStoreError.invalidToken }
            if mode == .failure { throw Failure() }
        }
        struct Failure: Error, CustomStringConvertible { var description: String { "sensitive-fixture-transport-error" } }
        func requestPasswordReset(email: String) throws { try check(); record("reset:" + email) }
        func requestEmailVerification(userID: UUID) throws { try check(); record("verify:" + userID.uuidString) }
        func resetPassword(token: String, newPassword: String, clientIP: String?) async throws { try check(); record("reset-confirm") }
        func verifyEmail(token: String, clientIP: String?) async throws { try check(); record("verify-confirm") }
        func emailVerificationStatus(userID: UUID) async throws -> AccountEmailVerificationStatus? {
            try check(); record("status:" + userID.uuidString)
            return userID == self.userID ? .init(email: "current@example.com", verifiedAt: verifiedAt) : nil
        }
    }

    private func withApp(service: Service? = nil, actor: AuthenticatedActor? = nil, production: Bool = false,
                         limited: Bool = false, _ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(production ? .production : .testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            if let service {
                app.accountRecoveryFactory = { _ in service }
                app.tokenHasher = AuthRouteTests.testHasher()
                let sessions = AuthRouteTests.StubSessionStore(actor: actor)
                app.sessionStoreFactory = { _ in sessions }
            }
            if limited { try configureRegistryRateLimiting(app, settings: .init(anonymous: 1, authenticated: 3, windowSeconds: 60)) }
            try app.register(collection: AuthController())
            try await body(app)
            try await app.asyncShutdown()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
    }

    func testDisabledMailAllowsConfirmationValidationButRejectsMailRequests() async throws {
        try await withApp { app in
            app.tokenHasher = AuthRouteTests.testHasher()
            app.passwordHasher = BcryptPasswordHasher()
            app.sessionStoreFactory = { _ in AuthRouteTests.StubSessionStore(actor: nil) }
            try await app.test(.GET, "api/auth/capabilities") { res async throws in
                XCTAssertEqual(try res.content.decode([String: Bool].self),
                    ["passwordReset": false, "emailVerification": false, "passwordResetConfirmation": true])
            }
            try await app.test(.POST, "api/auth/password-reset/request") { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
            }
            // 데이터베이스가 없으면 확인 경로도 닫힌다(request.db 접근으로 프로세스가 종료되지 않게).
            try await app.test(.POST, "api/auth/password-reset/confirm") { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
            }
        }
    }

    func testUnconfiguredRecoveryClosesBeforeSessionCSRFAndBodyValidation() async throws {
        try await withApp { app in
            for path in ["password-reset/request", "password-reset/confirm", "email-verification/request", "email-verification/confirm"] {
                try await app.test(.POST, "api/auth/" + path, beforeRequest: { req in
                    req.headers.contentType = .plainText
                    req.body = ByteBuffer(string: "not-json")
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .serviceUnavailable)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                    XCTAssertNil(res.headers.first(name: .setCookie))
                })
            }
            try await app.test(.GET, "api/auth/email-verification") { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
        }
    }

    func testUnconfiguredCapabilitiesArePublicAndUncacheable() async throws {
        try await withApp { app in
            try await app.test(.GET, "api/auth/capabilities") { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                let flags = try res.content.decode([String: Bool].self)
                XCTAssertEqual(flags, ["passwordReset": false, "emailVerification": false, "passwordResetConfirmation": false])
                XCTAssertNil(res.headers.first(name: .setCookie))
            }
        }
    }
    func testIncompleteSecurityConfigurationStillReportsDisabled() async throws {
        let service = Service()
        try await withApp(service: service) { app in
            app.tokenHasher = nil
            try await app.test(.GET, "api/auth/capabilities") { res async throws in
                XCTAssertEqual(try res.content.decode([String: Bool].self), ["passwordReset": false, "emailVerification": false, "passwordResetConfirmation": false])
            }
            try await app.test(.POST, "api/auth/password-reset/request") { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
            }
        }
        XCTAssertTrue(service.calls.isEmpty)
    }

    func testConfiguredRequestsAreEmptyAcceptedAndNormalized() async throws {
        let service = Service()
        try await withApp(service: service) { app in
            try await app.test(.GET, "api/auth/capabilities") { res async throws in
                XCTAssertEqual(try res.content.decode([String: Bool].self), ["passwordReset": true, "emailVerification": true, "passwordResetConfirmation": true])
            }
            for email in ["  PERSON@EXAMPLE.COM  ", "missing@example.com"] {
                try await app.test(.POST, "api/auth/password-reset/request", beforeRequest: { req in
                    req.addCSRF(hasher: AuthRouteTests.testHasher())
                    try req.content.encode(PasswordResetRequest(email: email))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .accepted)
                    XCTAssertEqual(res.body.readableBytes, 0)
                    XCTAssertNil(res.headers.first(name: .setCookie))
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                })
            }
        }
        XCTAssertEqual(service.calls, ["reset:person@example.com", "reset:missing@example.com"])
    }

    func testConfiguredPOSTRequiresCSRFJSONAndValidInputBeforeService() async throws {
        let service = Service()
        try await withApp(service: service) { app in
            for path in ["password-reset/request", "password-reset/confirm", "email-verification/request", "email-verification/confirm"] {
                try await app.test(.POST, "api/auth/" + path) { res async in
                    XCTAssertEqual(res.status, .forbidden)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                }
            }
            for (contentType, body, expected): (HTTPMediaType, String, HTTPResponseStatus) in [
                (.plainText, "not-json", .unsupportedMediaType), (.json, "{", .badRequest),
                (.json, "{}", .badRequest), (.json, "{\"email\":\"not-an-email\"}", .unprocessableEntity),
            ] {
                try await app.test(.POST, "api/auth/password-reset/request", beforeRequest: { req in
                    req.addCSRF(hasher: AuthRouteTests.testHasher())
                    req.headers.contentType = contentType
                    req.body = ByteBuffer(string: body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, expected) })
            }
            try await app.test(.POST, "api/auth/password-reset/confirm", beforeRequest: { req in
                req.addCSRF(hasher: AuthRouteTests.testHasher())
                try req.content.encode(PasswordResetConfirm(token: "fixture", newPassword: "short"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
        XCTAssertTrue(service.calls.isEmpty)
    }

    func testVerificationRequiresSessionAndUsesOnlySessionUserID() async throws {
        let id = UUID(), service = Service()
        let actor = AuthenticatedActor(userID: id, email: "stale-session@example.com", name: "Fixture", memberships: [])
        try await withApp(service: service) { app in
            try await app.test(.GET, "api/auth/email-verification") { res async in XCTAssertEqual(res.status, .unauthorized) }
            try await app.test(.POST, "api/auth/email-verification/request", beforeRequest: { req in
                req.addCSRF(hasher: AuthRouteTests.testHasher())
                try req.content.encode(EmailVerificationRequest())
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        }
        let current = Service(userID: id)
        try await withApp(service: current, actor: actor) { app in
            try await app.test(.POST, "api/auth/email-verification/request", beforeRequest: { req in
                req.headers.cookie = [SessionCookie.name: "fixture-session"]
                req.addCSRF(hasher: AuthRouteTests.testHasher())
                try req.content.encode(["email": "attacker@example.com", "userID": UUID().uuidString])
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .accepted)
                XCTAssertEqual(res.body.readableBytes, 0)
                XCTAssertNil(res.headers.first(name: .setCookie))
            })
            try await app.test(.GET, "api/auth/email-verification?email=attacker@example.com", headers: ["Cookie": "swr_session=fixture-session"]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let status = try res.content.decode(AccountEmailVerificationStatus.self)
                XCTAssertEqual(status.email, "current@example.com")
                XCTAssertNil(status.verifiedAt)
                XCTAssertFalse(res.body.string.contains(actor.email))
            }
        }
        XCTAssertEqual(current.calls, ["verify:" + id.uuidString, "status:" + id.uuidString])
        XCTAssertTrue(service.calls.isEmpty)
    }

    func testVerifiedStatusUsesContractDateTimeString() async throws {
        let id = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000.125)
        let service = Service(userID: id, verifiedAt: date)
        let actor = AuthenticatedActor(userID: id, email: "current@example.com", name: "Fixture", memberships: [])
        try await withApp(service: service, actor: actor) { app in
            try await app.test(.GET, "api/auth/email-verification", headers: ["Cookie": "swr_session=fixture-session"]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any]
                let timestamp = try XCTUnwrap(json?["verifiedAt"] as? String)
                let decoded = try XCTUnwrap(ISO8601DateFormatter().date(from: timestamp))
                XCTAssertEqual(decoded.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 1)
                XCTAssertEqual(json?["email"] as? String, "current@example.com")
            }
        }
    }

    func testConfirmSuccessClearsResetCookiesAndDoesNotCreateASession() async throws {
        for production in [false, true] {
            let service = Service()
            try await withApp(service: service, production: production) { app in
                try await app.test(.POST, "api/auth/password-reset/confirm", beforeRequest: { req in
                    req.headers.cookie = [SessionCookie.name: "fixture-session"]
                    req.addCSRF(hasher: AuthRouteTests.testHasher(), production: production)
                    try req.content.encode(PasswordResetConfirm(token: "synthetic-action-token", newPassword: "synthetic-new-password-fixture"))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .noContent)
                    XCTAssertEqual(res.body.readableBytes, 0)
                    for name in [SessionCookie.name, DashboardCSRF.cookieName(production: production)] {
                        let cookie = res.headers.setCookie?[name]
                        XCTAssertEqual(cookie?.maxAge, 0)
                        XCTAssertEqual(cookie?.string, "")
                        XCTAssertEqual(cookie?.isSecure, production)
                        XCTAssertEqual(cookie?.path, "/")
                    }
                    XCTAssertEqual(res.headers.setCookie?[SessionCookie.name]?.isHTTPOnly, true)
                })
                try await app.test(.POST, "api/auth/email-verification/confirm", beforeRequest: { req in
                    req.addCSRF(hasher: AuthRouteTests.testHasher(), production: production)
                    try req.content.encode(EmailVerificationConfirm(token: "synthetic-action-token"))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .noContent)
                    XCTAssertEqual(res.body.readableBytes, 0)
                    XCTAssertNil(res.headers.first(name: .setCookie))
                })
            }
            XCTAssertEqual(service.calls, ["reset-confirm", "verify-confirm"])
        }
    }

    func testServiceErrorsHaveNoSensitiveDetailOrCookies() async throws {
        for mode in [Service.Mode.invalid, .failure] {
            try await withApp(service: Service(mode: mode)) { app in
                for path in ["password-reset/confirm", "email-verification/confirm"] {
                    try await app.test(.POST, "api/auth/" + path, beforeRequest: { req in
                        req.addCSRF(hasher: AuthRouteTests.testHasher())
                        try req.content.encode(["token": "synthetic-action-token", "newPassword": "synthetic-new-password-fixture"])
                    }, afterResponse: { res async throws in
                        XCTAssertEqual(res.status, mode == .invalid ? .unprocessableEntity : .internalServerError)
                        XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                        XCTAssertNil(res.headers.first(name: .setCookie))
                        XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                        let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                        XCTAssertEqual(problem.status, Int(res.status.code))
                        XCTAssertNil(problem.detail)
                        for secret in ["synthetic-action-token", "synthetic-new-password-fixture", "sensitive-fixture-transport-error"] {
                            XCTAssertFalse(res.body.string.contains(secret))
                        }
                    })
                }
            }
        }
    }

    func testRegistryAndRecoveryHaveIndependentSourceIPBudgets() async throws {
        for registryFirst in [true, false] {
            let service = Service()
            try await withApp(service: service, limited: true) { app in
                app.get(":scope", "probe") { _ in HTTPStatus.ok }
                func registry(_ expected: HTTPResponseStatus) async throws {
                    try await app.test(.GET, "fixture/probe") { res async in XCTAssertEqual(res.status, expected) }
                }
                func recovery(_ expected: HTTPResponseStatus) async throws {
                    try await app.test(.POST, "api/auth/password-reset/request", beforeRequest: { req in
                        req.addCSRF(hasher: AuthRouteTests.testHasher())
                        try req.content.encode(PasswordResetRequest(email: "fixture@example.com"))
                    }, afterResponse: { res async in XCTAssertEqual(res.status, expected) })
                }
                if registryFirst {
                    try await registry(.ok)
                    try await registry(.tooManyRequests)
                    try await registry(.tooManyRequests)
                    try await recovery(.accepted)
                } else {
                    try await recovery(.accepted)
                    try await recovery(.tooManyRequests)
                    try await recovery(.tooManyRequests)
                    try await registry(.ok)
                }
            }
            XCTAssertEqual(service.calls.count, 1)
        }
    }

    func testRecoveryIsRateLimitedBeforeServiceEvenWithRegistryBearer() async throws {
        let service = Service()
        try await withApp(service: service, limited: true) { app in
            for expected in [HTTPResponseStatus.accepted, .tooManyRequests] {
                try await app.test(.POST, "api/auth/password-reset/request", beforeRequest: { req in
                    req.headers.bearerAuthorization = .init(token: "registry-bearer-fixture")
                    req.addCSRF(hasher: AuthRouteTests.testHasher())
                    try req.content.encode(PasswordResetRequest(email: "fixture@example.com"))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, expected)
                    if expected == .tooManyRequests {
                        XCTAssertNotNil(res.headers.first(name: "Retry-After"))
                        XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                        XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                    }
                })
            }
        }
        XCTAssertEqual(service.calls.count, 1)
    }

}
