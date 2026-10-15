import XCTVapor
import Fluent
import FluentPostgresDriver
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentSessionStore``의 **Postgres 통합** 테스트. 해시만 저장·만료/폐기 시 해석 실패·멤버십 로딩·멱등 폐기,
/// 그리고 token_hash CHECK를 실 DB로 검증한다. CI엔 DB가 없으므로 게이트 미충족 시 XCTSkip.
final class FluentSessionStoreTests: XCTestCase {
    private static func hasher() throws -> TokenHasher { try TokenHasher(pepper: "test-session-pepper") }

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

    private func seedUserWithOrg(_ app: Application) async throws -> UUID {
        let user = User(email: "u@example.com", name: "U")
        try await user.create(on: app.db)
        let org = try Organization(name: "Acme", slug: "acme")
        try await org.create(on: app.db)
        let membership = try Membership(userID: user.requireID(), organizationID: org.requireID(), role: .owner)
        try await membership.create(on: app.db)
        return try user.requireID()
    }

    func testLoginSessionRollsBackWhenActorCannotResolve() async throws {
        try await withDB { app in
            let userID = try await self.seedUserWithOrg(app)
            let store = FluentSessionStore(database: app.db)
            let hash = try Self.hasher().hash("expired-login-fixture")
            do {
                _ = try await store.createForLogin(.init(userID: userID, tokenHash: hash, expiresAt: Date().addingTimeInterval(-3600)))
                XCTFail("A login without a resolved actor must roll back")
            } catch { XCTAssertEqual(error as? SessionStoreError, .actorUnavailable) }
            let sessions = try await Session.query(on: app.db).count()
            let events = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(sessions, 0)
            XCTAssertEqual(events, 0)
        }
    }

    func testCreateStoresHashAndResolvesActorWithMemberships() async throws {
        try await withDB { app in
            let userID = try await self.seedUserWithOrg(app)
            let store = FluentSessionStore(database: app.db)
            let hash = try Self.hasher().hash("swr_plaintext")
            let stored = try await store.create(NewSessionRecord(
                userID: userID, tokenHash: hash, expiresAt: Date().addingTimeInterval(3600)))
            XCTAssertEqual(stored.userID, userID)

            // DB 행은 해시만 보관(소문자 64 hex).
            let row = try await Session.find(stored.id, on: app.db)
            XCTAssertEqual(row?.tokenHash, hash)
            XCTAssertEqual(row?.tokenHash.count, 64)

            // resolveActor → 사용자 + 멤버십.
            let actor = try await store.resolveActor(tokenHash: hash, now: Date())
            XCTAssertEqual(actor?.userID, userID)
            XCTAssertEqual(actor?.email, "u@example.com")
            XCTAssertEqual(actor?.memberships.count, 1)
            XCTAssertEqual(actor?.memberships.first?.slug, "acme")
            XCTAssertEqual(actor?.memberships.first?.role, .owner)
        }
    }

    func testExpiredAndRevokedSessionsDoNotResolve() async throws {
        try await withDB { app in
            let userID = try await self.seedUserWithOrg(app)
            let store = FluentSessionStore(database: app.db)

            // 만료된 세션 → nil.
            let expiredHash = try Self.hasher().hash("swr_expired")
            _ = try await store.create(NewSessionRecord(
                userID: userID, tokenHash: expiredHash, expiresAt: Date().addingTimeInterval(-60)))
            let expiredActor = try await store.resolveActor(tokenHash: expiredHash, now: Date())
            XCTAssertNil(expiredActor, "만료된 세션은 해석되지 않는다")

            // 폐기(멱등) → nil + 재폐기 성공.
            let liveHash = try Self.hasher().hash("swr_live")
            _ = try await store.create(NewSessionRecord(
                userID: userID, tokenHash: liveHash, expiresAt: Date().addingTimeInterval(3600)))
            try await store.revoke(tokenHash: liveHash)
            let revokedActor = try await store.resolveActor(tokenHash: liveHash, now: Date())
            XCTAssertNil(revokedActor, "폐기된 세션은 해석되지 않는다")
            try await store.revoke(tokenHash: liveHash)   // 멱등(없어도 성공)
        }
    }

    func testTokenHashCheckRejectsNonHex() async throws {
        try await withDB { app in
            // Session.init은 비-hex token_hash를 거부한다(평문 저장 방지).
            XCTAssertThrowsError(try Session(userID: UUID(), tokenHash: "not-a-sha256-hash", expiresAt: Date())) { error in
                XCTAssertEqual(error as? SessionError, .invalidHash)
            }
        }
    }
}
