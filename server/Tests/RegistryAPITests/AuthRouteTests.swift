import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// `/api/auth/*`(signup/login/logout/me)를 **DB 없이** 검증한다(스텁 UserDirectory/SessionManaging + bcrypt
/// cost 4 + 테스트 pepper). 계정 열거 방지(동일 401/202)·세션 쿠키·CSRF(415)·비밀 미노출을 라우트 수준에서 확인.
final class AuthRouteTests: XCTestCase {
    static func testHasher() -> TokenHasher { try! TokenHasher(pepper: "test-pepper") }
    static let pwHasher = BcryptPasswordHasher(cost: 4)

    // MARK: - Stubs

    struct StubUserDirectory: UserDirectory {
        var byEmail: [String: StoredUser]
        var createReturnsDuplicate: Bool
        init(users: [StoredUser] = [], createReturnsDuplicate: Bool = false) {
            self.byEmail = Dictionary(uniqueKeysWithValues: users.map { ($0.email, $0) })
            self.createReturnsDuplicate = createReturnsDuplicate
        }
        func findByEmail(_ email: String) async throws -> StoredUser? { byEmail[email] }
        func create(email: String, name: String, passwordHash: String) async throws -> Bool { !createReturnsDuplicate }
    }

    actor StubSessionStore: SessionManaging {
        let actor: AuthenticatedActor?
        let revokeThrows: Bool
        let loginError: SessionStoreError?
        private(set) var checkedPasswordHashes: [String] = []
        private(set) var created: [NewSessionRecord] = []
        private(set) var revoked: [String] = []
        init(actor: AuthenticatedActor? = nil, revokeThrows: Bool = false, loginError: SessionStoreError? = nil) {
            self.actor = actor
            self.revokeThrows = revokeThrows
            self.loginError = loginError
        }
        func create(_ record: NewSessionRecord) async throws -> StoredSession {
            created.append(record)
            return StoredSession(id: UUID(), userID: record.userID, expiresAt: record.expiresAt)
        }
        func createForLogin(_ record: NewSessionRecord, expectedPasswordHash: String) async throws -> AuthenticatedActor {
            checkedPasswordHashes.append(expectedPasswordHash)
            if let loginError { throw loginError }
            _ = try await create(record)
            guard let actor = try await resolveActor(tokenHash: record.tokenHash, now: Date()) else { throw SessionStoreError.actorUnavailable }
            return actor
        }
        func resolveActor(tokenHash: String, now: Date) async throws -> AuthenticatedActor? { actor }
        func revoke(tokenHash: String) async throws {
            if revokeThrows { throw SessionStoreError.hashCollision }
            revoked.append(tokenHash)
        }
        var createdRecords: [NewSessionRecord] { created }
        var revokedHashes: [String] { revoked }
    }

    actor VerifyCounter { private(set) var count = 0; func inc() { count += 1 } }
    struct SpyPasswordHasher: PasswordHashing {
        let inner: BcryptPasswordHasher
        let counter: VerifyCounter
        func hash(_ plaintext: String) async throws -> String { try await inner.hash(plaintext) }
        func verify(_ plaintext: String, against hash: String) async throws -> Bool {
            await counter.inc()
            return try await inner.verify(plaintext, against: hash)
        }
    }

    // MARK: - Harness

    private func withAuthApp(
        directory: any UserDirectory = StubUserDirectory(),
        sessionStore: any SessionManaging = StubSessionStore(),
        hasher: TokenHasher? = AuthRouteTests.testHasher(),
        passwordHasher: any PasswordHashing = AuthRouteTests.pwHasher,
        auditLog: (any AuditLogging)? = CapturingAuditLog(),
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.userDirectoryFactory = { _ in directory }
            app.sessionStoreFactory = { _ in sessionStore }
            app.tokenHasher = hasher
            app.passwordHasher = passwordHasher
            if let auditLog { app.auditLogFactory = { _ in auditLog } }
            try app.register(collection: AuthController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private static func makeUser(email: String, password: String, name: String = "User") async throws -> StoredUser {
        let hash = try await pwHasher.hash(password)
        return StoredUser(id: UUID(), email: email, name: name, passwordHash: hash)
    }

    // MARK: - signup (열거 방지)

    func testSignupReturns202WithoutCookieOrUserData() async throws {
        try await withAuthApp { app in
            try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(SignupRequest(email: "new@example.com", password: "correct horse battery", name: "New"))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .accepted)
                XCTAssertNil(res.headers.setCookie?[SessionCookie.name], "signup은 쿠키를 발급하지 않는다")
                XCTAssertFalse(res.body.string.contains("new@example.com"), "응답에 사용자 데이터 없음")
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
        }
    }

    func testSignupDuplicateEmailIsIndistinguishable() async throws {
        // 중복(directory가 false) 이어도 신규와 **동일한 202, 쿠키 없음** — 계정 존재 oracle 차단.
        try await withAuthApp(directory: StubUserDirectory(createReturnsDuplicate: true)) { app in
            try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(SignupRequest(email: "dup@example.com", password: "correct horse battery", name: nil))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .accepted)
                XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
            })
        }
    }

    func testSignupWeakPasswordReturns422() async throws {
        try await withAuthApp { app in
            try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(SignupRequest(email: "a@b.com", password: "short", name: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testSignupBadEmailReturns422() async throws {
        try await withAuthApp { app in
            try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(SignupRequest(email: "not-an-email", password: "correct horse battery", name: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testSignupNonJSONReturns415() async throws {
        try await withAuthApp { app in
            try await app.test(.POST, "api/auth/signup", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.contentType = .plainText
                req.body = ByteBuffer(string: "email=a@b.com&password=correcthorsebattery")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
        }
    }

    // MARK: - login (열거 방지 + 세션)

    func testLoginSuccessSetsCookieAndReturnsMe() async throws {
        let password = "correct horse battery staple"
        let user = try await Self.makeUser(email: "a@b.com", password: password, name: "Alice")
        let actor = AuthenticatedActor(userID: user.id, email: user.email, name: user.name, memberships: [
            ActorMembership(organizationID: UUID(), slug: "acme", name: "Acme", role: .owner),
        ])
        let store = StubSessionStore(actor: actor)
        try await withAuthApp(directory: StubUserDirectory(users: [user]), sessionStore: store) { app in
            var cookieToken: String?
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "a@b.com", password: password))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                let cookie = res.headers.setCookie?[SessionCookie.name]
                XCTAssertNotNil(cookie, "로그인은 세션 쿠키를 설정한다")
                // 쿠키 보안 속성을 라우트 응답 수준에서 확인(.testing이라 Secure는 off).
                XCTAssertEqual(cookie?.isHTTPOnly, true)
                XCTAssertEqual(cookie?.sameSite, .lax)
                XCTAssertEqual(cookie?.path, "/")
                XCTAssertEqual(cookie?.isSecure, false)
                cookieToken = cookie?.string
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                XCTAssertFalse(res.body.string.contains(password), "본문에 비밀번호 없음")
                XCTAssertFalse(res.body.string.contains("swr_"), "본문에 평문 토큰 없음")
                XCTAssertTrue(res.body.string.contains("acme"), "MeResponse에 멤버십 포함")
            })
            // 스토어에는 **해시만** 전달된다(평문 아님) — 쿠키 평문의 peppered 해시와 일치.
            let created = await store.createdRecords
            XCTAssertEqual(created.count, 1)
            let token = try XCTUnwrap(cookieToken)
            XCTAssertEqual(created.first?.tokenHash, Self.testHasher().hash(token))
            XCTAssertNotEqual(created.first?.tokenHash, token)
            XCTAssertEqual(created.first?.tokenHash.count, 64)
        }
    }

    func testLoginSuccessDoesNotDuplicateStoreAudit() async throws {
        let password = "correct horse battery staple"
        let user = try await Self.makeUser(email: "a@b.com", password: password, name: "Alice")
        let actor = AuthenticatedActor(userID: user.id, email: user.email, name: user.name, memberships: [])
        let audit = CapturingAuditLog()
        try await withAuthApp(directory: StubUserDirectory(users: [user]), sessionStore: StubSessionStore(actor: actor), auditLog: audit) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "a@b.com", password: password))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
            })
        }
        let records = await audit.all()
        XCTAssertTrue(records.isEmpty)
        let leaked = await audit.leaks(password)
        XCTAssertFalse(leaked, "감사 로그에 비밀번호 미포함")
    }

    func testChangedPasswordDuringLoginFailsClosedWithRequiredAuditAndNoCookie() async throws {
        let password = "changed-password-login-fixture"
        let user = try await Self.makeUser(email: "fixture@example.com", password: password)
        for configuredAudit in [true, false] {
            let store = StubSessionStore(loginError: .credentialsChanged)
            let audit = CapturingAuditLog()
            try await withAuthApp(directory: StubUserDirectory(users: [user]), sessionStore: store,
                                  auditLog: configuredAudit ? audit : nil) { app in
                try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                    req.addCSRF(hasher: Self.testHasher())
                    try req.content.encode(LoginRequest(email: user.email, password: password))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, configuredAudit ? .unauthorized : .internalServerError)
                    XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
                    XCTAssertFalse(res.body.string.contains(password))
                    if let hash = user.passwordHash { XCTAssertFalse(res.body.string.contains(hash)) }
                })
            }
            let hashes = await store.checkedPasswordHashes
            XCTAssertEqual(hashes.count, 1)
            XCTAssertEqual(hashes.first, user.passwordHash)
            let created = await store.createdRecords
            XCTAssertTrue(created.isEmpty)
            let records = await audit.all()
            XCTAssertEqual(records.count, configuredAudit ? 1 : 0)
            if let event = records.first {
                XCTAssertEqual(event.action, "auth.login.failed")
                XCTAssertEqual(event.subject, user.email)
                XCTAssertNil(event.actorUserID)
            }
        }
    }

    func testLoginFailureWithoutRequiredAuditLoggerReturns500() async throws {
        struct BestEffortOnly: AuditLogging {
            func record(_ record: AuditRecord) async {}
        }
        for logger: (any AuditLogging)? in [nil, BestEffortOnly()] {
            try await withAuthApp(auditLog: logger) { app in
                try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                    req.addCSRF(hasher: try XCTUnwrap(app.tokenHasher), production: app.environment == .production)
                    try req.content.encode(LoginRequest(email: "ghost@example.com", password: "attempted-password"))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                    XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
                    XCTAssertFalse(res.body.string.contains("attempted-password"))
                })
            }
        }
    }

    func testLoginFailureIsAudited() async throws {
        let audit = CapturingAuditLog()
        try await withAuthApp(directory: StubUserDirectory(), auditLog: audit) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "ghost@example.com", password: "an attempted password"))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status.code, 401)
            })
        }
        let rec = await audit.first(action: "auth.login.failed")
        XCTAssertEqual(rec?.subject, "ghost@example.com")
        XCTAssertNil(rec?.actorUserID, "실패 로그인은 사용자 FK 없음(미존재 가능)")
        XCTAssertNil(rec?.actorLabel, "실패 로그인은 actor에 귀속하지 않는다(임의 email로 피해자 계정 감사 위조 방지)")
        let leaked = await audit.leaks("an attempted password")
        XCTAssertFalse(leaked, "실패 감사에 시도 비밀번호 미포함")
    }

    func testBlankEmailLoginFailureIsStillAudited() async throws {
        // 공백뿐인 email → 정규화 시 빈 문자열 → placeholder subject로 **반드시 기록**된다(blank subject는
        // AuditEvent가 거부 → best-effort라 조용히 누락되어 brute-force 탐지에 공백이 생긴다).
        let audit = CapturingAuditLog()
        try await withAuthApp(directory: StubUserDirectory(), auditLog: audit) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "   ", password: "an attempted password"))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status.code, 401)
            })
        }
        let rec = await audit.first(action: "auth.login.failed")
        XCTAssertEqual(rec?.subject, "(blank)", "빈 식별자도 placeholder로 기록(누락 방지)")
    }

    func testLoginFailureBranchesAreIndistinguishable() async throws {
        // 열거 방지 핵심: 미존재 이메일 / 틀린 비밀번호 / NULL 해시 세 경로가 **바이트 동일**(본문·헤더·쿠키)해야 한다.
        let wrongPwUser = try await Self.makeUser(email: "real@example.com", password: "the right password 12")
        let nullHashUser = StoredUser(id: UUID(), email: "null@example.com", name: "N", passwordHash: nil)

        // problem+json 키 순서는 비결정적(분기 무관 무작위 — oracle 아님)이므로 **의미적**으로 비교한다:
        // 디코드한 RegistryProblem(상태/제목/detail) + 헤더(쿠키·캐시·WWW-Authenticate)가 분기 간 동일해야 한다.
        struct Captured: Equatable { var status: UInt; var problem: RegistryProblem?; var setCookie: String?; var cacheControl: String?; var wwwAuth: String? }
        func capture(_ directory: StubUserDirectory, email: String) async throws -> Captured {
            var out = Captured(status: 0, problem: nil, setCookie: nil, cacheControl: nil, wwwAuth: nil)
            try await withAuthApp(directory: directory) { app in
                try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                    try req.content.encode(LoginRequest(email: email, password: "an attempted password"))
                }, afterResponse: { res async in
                    out = Captured(
                        status: res.status.code,
                        problem: try? JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.string.utf8)),
                        setCookie: res.headers.setCookie?[SessionCookie.name]?.string,
                        cacheControl: res.headers.first(name: .cacheControl),
                        wwwAuth: res.headers.first(name: .wwwAuthenticate))
                })
            }
            return out
        }

        let unknown = try await capture(StubUserDirectory(), email: "ghost@example.com")
        let wrongPw = try await capture(StubUserDirectory(users: [wrongPwUser]), email: "real@example.com")
        let nullHash = try await capture(StubUserDirectory(users: [nullHashUser]), email: "null@example.com")

        XCTAssertEqual(unknown.status, 401)
        XCTAssertNotNil(unknown.problem)
        XCTAssertEqual(unknown, wrongPw, "미존재 vs 틀린 비밀번호 구분 불가")
        XCTAssertEqual(wrongPw, nullHash, "틀린 비밀번호 vs NULL 해시 구분 불가")
        // 어느 401 경로도 쿠키/계정 데이터를 누설하지 않는다.
        XCTAssertNil(unknown.setCookie)
        XCTAssertEqual(unknown.problem?.detail, "이메일 또는 비밀번호가 올바르지 않습니다.")
    }

    func testLogoutClearsCookieEvenWhenRevokeFails() async throws {
        // 폐기 best-effort: revoke가 실패해도 쿠키는 지우고 204(로그아웃은 항상 성공).
        let store = StubSessionStore(revokeThrows: true)
        try await withAuthApp(sessionStore: store) { app in
            try await app.test(.POST, "api/auth/logout", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_tok")))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
                XCTAssertEqual(res.headers.setCookie?[SessionCookie.name]?.maxAge, 0)
            })
        }
    }

    func testLoginUnknownEmailReturns401() async throws {
        try await withAuthApp(directory: StubUserDirectory()) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "ghost@example.com", password: "correct horse battery"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        }
    }

    func testLoginWrongPasswordReturns401() async throws {
        let user = try await Self.makeUser(email: "a@b.com", password: "the right password 12")
        try await withAuthApp(directory: StubUserDirectory(users: [user])) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "a@b.com", password: "the wrong password 12"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        }
    }

    func testLoginNullPasswordHashReturns401() async throws {
        // password_hash가 NULL인 부분 가입 사용자는 로그인 불가(fail-closed).
        let user = StoredUser(id: UUID(), email: "a@b.com", name: "A", passwordHash: nil)
        try await withAuthApp(directory: StubUserDirectory(users: [user])) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "a@b.com", password: "any password here"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        }
    }

    func testLoginRunsVerifyEvenWhenUserAbsent() async throws {
        // 사용자 부재여도 더미 해시로 verify를 1회 실행해 타이밍을 균질화한다(계정 열거 방지).
        let counter = VerifyCounter()
        let spy = SpyPasswordHasher(inner: Self.pwHasher, counter: counter)
        try await withAuthApp(directory: StubUserDirectory(), passwordHasher: spy) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "ghost@example.com", password: "correct horse battery"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
            let count = await counter.count
            XCTAssertEqual(count, 1, "사용자 부재여도 verify가 정확히 1회 실행")
        }
    }

    func testLoginWithoutPepperReturns503() async throws {
        try await withAuthApp(hasher: nil) { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                try req.content.encode(LoginRequest(email: "a@b.com", password: "correct horse battery"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .serviceUnavailable) })
        }
    }

    func testLoginNonJSONReturns415() async throws {
        try await withAuthApp { app in
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.contentType = .plainText
                req.body = ByteBuffer(string: "x")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
        }
    }

    // MARK: - logout (멱등)

    func testLogoutClearsCookieAndRevokes() async throws {
        let store = StubSessionStore()
        let token = "swr_sessiontoken"
        try await withAuthApp(sessionStore: store) { app in
            try await app.test(.POST, "api/auth/logout", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: token)))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
                XCTAssertEqual(res.headers.setCookie?[SessionCookie.name]?.maxAge, 0, "쿠키 즉시 만료")
            })
            let revoked = await store.revokedHashes
            XCTAssertEqual(revoked, [Self.testHasher().hash(token)], "세션 토큰 해시로 폐기")
        }
    }

    func testLogoutWithoutSessionCookieWithCSRFReturns204() async throws {
        try await withAuthApp { app in
            try await app.test(.POST, "api/auth/logout", beforeRequest: { req in
                req.addCSRF(hasher: Self.testHasher())
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
            })
        }
    }

    // MARK: - me (세션 가드)

    func testMeReturnsUserAndMemberships() async throws {
        let actor = AuthenticatedActor(userID: UUID(), email: "a@b.com", name: "Alice", memberships: [
            ActorMembership(organizationID: UUID(), slug: "acme", name: "Acme", role: .member),
        ])
        try await withAuthApp(sessionStore: StubSessionStore(actor: actor)) { app in
            try await app.test(.GET, "api/auth/me", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("a@b.com"))
                XCTAssertTrue(res.body.string.contains("acme"))
                XCTAssertTrue(res.body.string.contains("member"))
            })
        }
    }

    func testMeWithoutCookieReturns401() async throws {
        try await withAuthApp(sessionStore: StubSessionStore(actor: nil)) { app in
            try await app.test(.GET, "api/auth/me", afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
            })
        }
    }

    func testMeWithExpiredOrRevokedSessionReturns401() async throws {
        // 스토어가 nil을 반환(만료/폐기/미일치) → 401.
        try await withAuthApp(sessionStore: StubSessionStore(actor: nil)) { app in
            try await app.test(.GET, "api/auth/me", beforeRequest: { req in
                defer { if let hasher = app.tokenHasher { req.addCSRF(hasher: hasher, production: app.environment == .production) } }
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_stale")))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
            })
        }
    }
}
