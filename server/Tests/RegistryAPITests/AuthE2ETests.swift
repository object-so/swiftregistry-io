import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

/// `/api/auth/*`의 **Postgres 통합** E2E. 실제 DB로 가입→로그인→/me→로그아웃→(stale)401 수용 흐름과 평문
/// 미저장을 검증한다. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1` + `DATABASE_URL`이 없으면 XCTSkip.
final class AuthE2ETests: XCTestCase {
    private func withApp(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — Postgres 통합 테스트 건너뜀.")
        }
        guard let dbURL = ProcessInfo.processInfo.environment["DATABASE_URL"], !dbURL.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — Postgres 통합 테스트 건너뜀.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            // 실제 와이어링(테스트 pepper + 빠른 bcrypt).
            RegistryRouting.installProblemRenderer(app)
            app.tokenHasher = try TokenHasher(pepper: "test-pepper")
            app.passwordHasher = BcryptPasswordHasher(cost: 4)
            configureSessionStore(app)
            configureUserDirectory(app)
            configureAuditLog(app, redactor: .init())
            try app.register(collection: AuthController())
            try await body(app)
        } catch {
            try? await app.autoRevert(); try? await app.asyncShutdown(); throw error
        }
        try? await app.autoRevert()
        try await app.asyncShutdown()
    }

    private enum AuditInsertFailure: Error { case injected }

    private struct RejectAuditInsert: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: db)
            throw AuditInsertFailure.injected
        }
    }

    func testLoginPersistsSessionAndAuditTogether() async throws {
        try await withApp { app in
            let password = "correct horse battery staple"
            let hash = try await XCTUnwrap(app.passwordHasher).hash(password)
            let user = User(email: "login-audit@example.com", name: "Login", passwordHash: hash)
            try await user.create(on: app.db)
            var token: String?
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                req.addCSRF(hasher: try XCTUnwrap(app.tokenHasher), production: app.environment == .production)
                try req.content.encode(LoginRequest(email: "LOGIN-AUDIT@example.com", password: password))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                token = res.headers.setCookie?[SessionCookie.name]?.string
                XCTAssertNotNil(token)
            })
            let session = try await Session.query(on: app.db).first()
            XCTAssertEqual(session?.$user.id, user.id)
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 1)
            let event = try XCTUnwrap(events.first)
            XCTAssertEqual(event.action, "auth.login.succeeded")
            XCTAssertEqual(event.outcome, .success)
            XCTAssertEqual(event.subject, user.email)
            XCTAssertEqual(event.$actor.id, user.id)
            XCTAssertEqual(event.actorLabel, user.email)
            XCTAssertNil(event.$organization.id)
            XCTAssertNotNil(event.createdAt)
            let values = [event.action, event.subject, event.actorLabel, event.detail, event.ip].compactMap { $0 }.joined(separator: " ")
            XCTAssertFalse(values.contains(password))
            XCTAssertFalse(values.contains(try XCTUnwrap(token)))
            XCTAssertFalse(values.contains(try XCTUnwrap(session).tokenHash))
        }
    }

    func testLoginAuditFailureDoesNotIssueSessionOrCookie() async throws {
        try await withApp { app in
            let password = "correct horse battery staple"
            let hash = try await XCTUnwrap(app.passwordHasher).hash(password)
            let user = User(email: "login-audit@example.com", name: "Login", passwordHash: hash)
            try await user.create(on: app.db)
            app.databases.middleware.use(RejectAuditInsert(), on: .psql)
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                req.addCSRF(hasher: try XCTUnwrap(app.tokenHasher), production: app.environment == .production)
                try req.content.encode(LoginRequest(email: user.email, password: password))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .internalServerError)
                XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
            })
            let sessions = try await Session.query(on: app.db).count()
            let events = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(sessions, 0)
            XCTAssertEqual(events, 0)
            let persistedUser = try await User.find(user.requireID(), on: app.db)
            XCTAssertNotNil(persistedUser)
        }
    }

    func testFailedLoginPersistsAnonymousAuditBefore401() async throws {
        try await withApp { app in
            let hash = try await XCTUnwrap(app.passwordHasher).hash("correct-password-fixture")
            try await User(email: "known@example.com", name: "Known", passwordHash: hash).create(on: app.db)
            for email in ["known@example.com", "missing@example.com", "   "] {
                try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                    req.addCSRF(hasher: try XCTUnwrap(app.tokenHasher), production: app.environment == .production)
                    try req.content.encode(LoginRequest(email: email, password: "wrong-password-fixture"))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unauthorized)
                    XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
                    XCTAssertFalse(res.body.string.contains("wrong-password-fixture"))
                })
            }
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(Set(events.map(\.subject)), ["known@example.com", "missing@example.com", "(blank)"])
            XCTAssertEqual(events.count, 3)
            for event in events {
                XCTAssertEqual(event.action, "auth.login.failed")
                XCTAssertEqual(event.outcome, .denied)
                XCTAssertEqual(event.detail, "invalid credentials")
                XCTAssertNil(event.$actor.id)
                XCTAssertNil(event.actorLabel)
                XCTAssertNil(event.$organization.id)
                XCTAssertNil(event.organizationLabel)
                XCTAssertNotNil(event.createdAt)
            }
            let sessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(sessions, 0)
        }
    }

    func testFailedLoginAuditInsertFailureReturnsServerError() async throws {
        try await withApp { app in
            let hash = try await XCTUnwrap(app.passwordHasher).hash("correct-password-fixture")
            try await User(email: "known@example.com", name: "Known", passwordHash: hash).create(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE audit_events ADD CONSTRAINT reject_failed_login_fixture CHECK (action <> 'auth.login.failed')").run()
            for email in ["known@example.com", "missing@example.com", "   "] {
                try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                    req.addCSRF(hasher: try XCTUnwrap(app.tokenHasher), production: app.environment == .production)
                    try req.content.encode(LoginRequest(email: email, password: "wrong-password-fixture"))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                    XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
                    XCTAssertFalse(res.body.string.contains("wrong-password-fixture"))
                })
            }
            let events = try await AuditEvent.query(on: app.db).count()
            let sessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(events, 0)
            XCTAssertEqual(sessions, 0)
        }
    }

    func testSignupLoginMeLogoutFlow() async throws {
        try await withApp { app in
            let email = "alice@example.com"
            let password = "correct horse battery staple"

            // 1) 가입 → 202(쿠키 없음).
            try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(SignupRequest(email: email, password: password, name: "Alice"))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .accepted)
                XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
            })

            // 2) 로그인 → 200 + 세션 쿠키.
            var sessionToken: String?
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: email, password: password))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                sessionToken = res.headers.setCookie?[SessionCookie.name]?.string
                XCTAssertNotNil(sessionToken)
            })
            let token = try XCTUnwrap(sessionToken)
            XCTAssertTrue(token.hasPrefix("swr_"))

            // DB엔 평문이 아니라 해시만 저장된다.
            let row = try await Session.query(on: app.db).first()
            XCTAssertNotNil(row)
            XCTAssertEqual(row?.tokenHash, try TokenHasher(pepper: "test-pepper").hash(token))
            XCTAssertNotEqual(row?.tokenHash, token)

            // 3) /me(쿠키) → 200, 이메일 일치.
            try await app.test(.GET, "api/auth/me", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: token)))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains(email))
            })

            // 4) 로그아웃(쿠키) → 204.
            try await app.test(.POST, "api/auth/logout", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: token)))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
            })

            // 5) 같은 쿠키로 /me → 401(세션 폐기됨).
            try await app.test(.GET, "api/auth/me", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: token)))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
            })
        }
    }

    func testLoginWrongPasswordReturns401AgainstPersistedUser() async throws {
        try await withApp { app in
            let email = "bob@example.com"
            try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(SignupRequest(email: email, password: "the right password 12", name: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .accepted) })

            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: email, password: "the wrong password 12"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        }
    }

    func testDuplicateSignupKeepsSingleRow() async throws {
        try await withApp { app in
            let email = "dup@example.com"
            for _ in 0..<2 {
                try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                    try req.content.encode(SignupRequest(email: email, password: "correct horse battery staple", name: nil))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .accepted) })
            }
            let count = try await User.query(on: app.db).filter(\.$email == email).count()
            XCTAssertEqual(count, 1, "중복 가입이 행을 늘리지 않는다")
        }
    }
}
