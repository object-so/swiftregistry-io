import XCTVapor
import Fluent
import FluentPostgresDriver
@testable import RegistryAPI
@testable import RegistryCore

/// ``PublishTokenAuthenticator``의 DB 토큰 경로(Postgres 통합). 폐기(revoked_at)·만료 토큰이 인증 경로에서
/// 거부되는지 검증한다. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1` + `DATABASE_URL`이 없으면 XCTSkip.
final class PublishTokenAuthenticatorTests: XCTestCase {
    /// 테스트용 pepper(운영 값과 무관). 시딩 해시와 인증기가 같은 pepper를 써야 매칭된다.
    private static let pepper = "test-token-hash-pepper"
    private static func hasher() throws -> TokenHasher { try TokenHasher(pepper: pepper) }

    private func withDB(_ body: (Application) async throws -> Void) async throws {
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
            try await body(app)
        } catch {
            try? await app.autoRevert(); try? await app.asyncShutdown(); throw error
        }
        try? await app.autoRevert()
        try await app.asyncShutdown()
    }

    func testActiveTokenAuthenticatesAndRevokedIsRejected() async throws {
        try await withDB { app in
            let organization = try Organization(name: "Acme", slug: "acme")
            try await organization.create(on: app.db)
            let orgID = try organization.requireID()

            let plaintext = "secret-token-value"
            let token = try Token(organizationID: orgID, name: "ci",
                                  tokenHash: try Self.hasher().hash(plaintext), scopes: [.write])
            try await token.create(on: app.db)

            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: try Self.hasher(), envToken: nil)

            // 활성 토큰 → 인증 성공(조직 귀속).
            let identity = try await authenticator.authenticate(bearer: plaintext, clientIP: nil)
            XCTAssertEqual(identity.organizationID, orgID)
            // 감사 테넌트 귀속용 org slug가 신원에 적재된다(누락 시 실패 감사가 org FK를 떨군다 — #39 Codex).
            XCTAssertEqual(identity.organizationLabel, "acme")
            XCTAssertTrue(identity.hasScope(.write))

            // 폐기(revoked_at 설정) → 인증 거부.
            token.revokedAt = Date()
            try await token.update(on: app.db)
            await XCTAssertThrowsErrorAsync(try await authenticator.authenticate(bearer: plaintext, clientIP: nil)) { error in
                XCTAssertTrue(error is AuthError, "revoked token must be rejected with AuthError")
            }
        }
    }

    func testExpiredTokenIsRejected() async throws {
        try await withDB { app in
            let organization = try Organization(name: "Acme", slug: "acme")
            try await organization.create(on: app.db)
            let orgID = try organization.requireID()
            let plaintext = "expired-token"
            let token = try Token(organizationID: orgID, name: "old",
                                  tokenHash: try Self.hasher().hash(plaintext), scopes: [.write],
                                  expiresAt: Date().addingTimeInterval(-3600))
            try await token.create(on: app.db)
            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: try Self.hasher(), envToken: nil)
            await XCTAssertThrowsErrorAsync(try await authenticator.authenticate(bearer: plaintext, clientIP: nil)) { error in
                XCTAssertEqual(error as? AuthError, .expired)
            }
        }
    }

    func testLastUsedTrackingRecordsTimestampAndIP() async throws {
        try await withDB { app in
            let organization = try Organization(name: "Acme", slug: "acme")
            try await organization.create(on: app.db)
            let orgID = try organization.requireID()
            let plaintext = "usage-token"
            let token = try Token(organizationID: orgID, name: "ci",
                                  tokenHash: try Self.hasher().hash(plaintext), scopes: [.write])
            try await token.create(on: app.db)
            XCTAssertNil(token.lastUsedAt)

            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: try Self.hasher(), envToken: nil)
            _ = try await authenticator.authenticate(bearer: plaintext, clientIP: "203.0.113.7")

            // 인증 성공 시 last_used_at/ip가 영속에 기록된다(재조회로 확인).
            let refetched = try await Token.find(token.requireID(), on: app.db)
            XCTAssertNotNil(refetched?.lastUsedAt)
            XCTAssertEqual(refetched?.lastUsedIP, "203.0.113.7")
        }
    }

    func testLastUsedTrackingThrottlesWithinWindow() async throws {
        try await withDB { app in
            let organization = try Organization(name: "Acme", slug: "acme")
            try await organization.create(on: app.db)
            let orgID = try organization.requireID()
            let plaintext = "throttle-token"
            // 직전 사용이 방금(throttle 창 이내)으로 기록된 토큰 — 재인증해도 갱신을 건너뛴다.
            let recent = Date()
            let token = try Token(organizationID: orgID, name: "ci",
                                  tokenHash: try Self.hasher().hash(plaintext), scopes: [.write])
            token.lastUsedAt = recent
            token.lastUsedIP = "198.51.100.1"
            try await token.create(on: app.db)

            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: try Self.hasher(), envToken: nil)
            _ = try await authenticator.authenticate(bearer: plaintext, clientIP: "203.0.113.7")

            // throttle: IP는 직전 값 그대로(새 IP로 덮어쓰지 않음) — 창 이내 갱신을 건너뛴 증거.
            let refetched = try await Token.find(token.requireID(), on: app.db)
            XCTAssertEqual(refetched?.lastUsedIP, "198.51.100.1")
        }
    }

    /// pepper 미설정(hasher nil) → DB 토큰 인증은 **DB를 건드리기 전에** fail-closed로 거부된다. env 토큰
    /// 경로는 계속 동작한다. lazy postgres를 구성하되(쿼리 전엔 접속 안 함) 어떤 경우에도 쿼리하지 않으므로
    /// 실 DB 없이 CI에서도 실행된다(게이트 없음).
    func testNilHasherDisablesDBTokenAuthFailClosed() async throws {
        let app = try await Application.make(.testing)
        do {
            // 접속 불가 포트로 lazy 구성 — hasher nil 경로가 쿼리 전에 거부됨을 보장(쿼리 시 접속하면 실패).
            app.databases.use(.postgres(configuration: SQLPostgresConfiguration(
                hostname: "127.0.0.1", port: 1, username: "x", password: "x", database: "x", tls: .disable)), as: .psql)

            let disabled = PublishTokenAuthenticator(db: app.db, hasher: nil, envToken: nil)
            await XCTAssertThrowsErrorAsync(try await disabled.authenticate(bearer: "anything", clientIP: nil)) { error in
                XCTAssertEqual(error as? AuthError, .invalidToken, "pepper 없으면 DB 토큰은 fail-closed로 거부")
            }

            // hasher nil이어도 dev env 토큰 경로는 동작한다(DB 무관).
            let withEnv = PublishTokenAuthenticator(db: app.db, hasher: nil, envToken: "dev-secret")
            let identity = try await withEnv.authenticate(bearer: "dev-secret", clientIP: nil)
            XCTAssertEqual(identity.actorLabel, "env:PUBLISH_TOKEN")
            XCTAssertTrue(identity.hasScope(.write))
        } catch {
            try? await app.asyncShutdown(); throw error
        }
        try await app.asyncShutdown()
    }

    func testWrongPepperDoesNotAuthenticate() async throws {
        try await withDB { app in
            let organization = try Organization(name: "Acme", slug: "acme")
            try await organization.create(on: app.db)
            let orgID = try organization.requireID()
            let plaintext = "pepper-sensitive-token"
            // pepper-A로 해시해 저장.
            let token = try Token(organizationID: orgID, name: "ci",
                                  tokenHash: try TokenHasher(pepper: "pepper-A").hash(plaintext), scopes: [.write])
            try await token.create(on: app.db)

            // pepper-B 인증기로는 해시가 달라 매칭되지 않는다(pepper가 load-bearing임을 증명).
            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: try TokenHasher(pepper: "pepper-B"), envToken: nil)
            await XCTAssertThrowsErrorAsync(try await authenticator.authenticate(bearer: plaintext, clientIP: nil)) { error in
                XCTAssertEqual(error as? AuthError, .invalidToken)
            }
        }
    }
}
