import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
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
            // Lock holders, competing transactions and observers need independent connections.
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL), maxConnectionsPerEventLoop: 4), as: .psql)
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
        let user = User(email: "u@example.com", name: "U", passwordHash: "verified-password-hash-fixture")
        try await user.create(on: app.db)
        let org = try Organization(name: "Acme", slug: "acme")
        try await org.create(on: app.db)
        let membership = try Membership(userID: user.requireID(), organizationID: org.requireID(), role: .owner)
        try await membership.create(on: app.db)
        return try user.requireID()
    }

    private static func waitForCredentialLock(on database: any Database) async throws -> Bool {
        let sql = database as! any SQLDatabase
        struct Count: Decodable { let count: Int }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            let row = try await sql.raw("""
                SELECT count(*) AS count FROM pg_stat_activity
                WHERE datname = current_database() AND pid <> pg_backend_pid()
                  AND wait_event_type = 'Lock' AND query LIKE '%password_hash%FROM users%FOR UPDATE%'
                """).first(decoding: Count.self)
            if row?.count == 1 { return true }
            await Task.yield()
        }
        return false
    }

    func testLoginWaitsForConcurrentPasswordChangeAndRechecksItsVerifiedHash() async throws {
        try await withDB { app in
            let userID = try await self.seedUserWithOrg(app)
            let store = FluentSessionStore(database: app.db)
            let hash = try Self.hasher().hash("concurrent-login-fixture")
            let (login, waited) = try await app.db.transaction { holder in
                let sql = holder as! any SQLDatabase
                try await sql.raw("SELECT id FROM users WHERE id = \(bind: userID) FOR UPDATE").run()
                let login = Task {
                    do {
                        _ = try await store.createForLogin(.init(userID: userID, tokenHash: hash,
                                                                expiresAt: Date().addingTimeInterval(3600)),
                                                           expectedPasswordHash: "verified-password-hash-fixture")
                        return "unexpected-success"
                    } catch { return String(describing: error) }
                }
                let waiting: Bool
                do { waiting = try await Self.waitForCredentialLock(on: app.db) }
                catch { waiting = false }
                try await sql.raw("UPDATE users SET password_hash = 'changed-password-hash-fixture' WHERE id = \(bind: userID)").run()
                return (login, waiting)
            }
            let result = await login.value
            XCTAssertTrue(waited, "The login must be observed waiting on the held PostgreSQL user lock")
            XCTAssertEqual(result, "credentialsChanged")
            let sessions = try await Session.query(on: app.db).count()
            let events = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(sessions, 0)
            XCTAssertEqual(events, 0)
        }
    }

    func testLoginRejectsStalePasswordVerificationWithoutPersistingSessionOrAudit() async throws {
        try await withDB { app in
            let userID = try await self.seedUserWithOrg(app)
            let storedUser = try await User.find(userID, on: app.db)
            let user = try XCTUnwrap(storedUser)
            let verifiedHash = "password-hash-before-reset-fixture"
            user.passwordHash = verifiedHash
            try await user.update(on: app.db)
            user.passwordHash = "password-hash-after-reset-fixture"
            try await user.update(on: app.db)
            XCTAssertNotEqual(user.passwordHash, verifiedHash)
            let store = FluentSessionStore(database: app.db)
            let generated = try Self.hasher().generate()
            var rejected = false
            do {
                _ = try await store.createForLogin(.init(userID: userID, tokenHash: generated.hash,
                                                        expiresAt: Date().addingTimeInterval(3600)), expectedPasswordHash: verifiedHash)
            } catch {
                rejected = true
                XCTAssertEqual(String(describing: error), "credentialsChanged")
            }
            XCTAssertTrue(rejected, "A password verification predating reset must not mint a new session")
            let sessions = try await Session.query(on: app.db).count()
            let events = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(sessions, 0)
            XCTAssertEqual(events, 0)
        }
    }

    func testLoginSessionRollsBackWhenActorCannotResolve() async throws {
        try await withDB { app in
            let userID = try await self.seedUserWithOrg(app)
            let store = FluentSessionStore(database: app.db)
            let hash = try Self.hasher().hash("expired-login-fixture")
            do {
                _ = try await store.createForLogin(.init(userID: userID, tokenHash: hash, expiresAt: Date().addingTimeInterval(-3600)),
                                                   expectedPasswordHash: "verified-password-hash-fixture")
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
