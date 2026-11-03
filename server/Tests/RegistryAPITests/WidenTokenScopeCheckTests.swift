import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

/// `WidenTokenScopeCheck` 마이그레이션의 **Postgres 통합** 검증. `tokens.scopes` CHECK가 Phase 4 세분
/// 스코프(`package:*`/`org:*`)를 받아들이면서도 알 수 없는 스코프는 여전히 거부하는지 실제 DB로 확인한다.
/// CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1` + `DATABASE_URL`이 없으면 `XCTSkip`한다.
final class WidenTokenScopeCheckTests: XCTestCase {
    private func withDB(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — Postgres 통합 테스트 건너뜀.")
        }
        guard let dbURL = ProcessInfo.processInfo.environment["DATABASE_URL"], !dbURL.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — Postgres 통합 테스트 건너뜀(CI엔 DB 없음).")
        }
        let app = try await Application.make(.testing)
        // `WidenTokenScopeCheck.revert`는 좁은(legacy) CHECK를 되살리므로, 세분 스코프 행이 남아 있으면
        // 위반(23514)으로 실패한다(narrowing 되돌림의 정상 동작). 테스트 격리를 위해 revert 전에 tokens를 비운다.
        func cleanRevert() async {
            try? await Token.query(on: app.db).delete()
            try? await app.autoRevert()
        }
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            await cleanRevert()
            try await app.autoMigrate()
            try await body(app)
        } catch {
            await cleanRevert()
            try? await app.asyncShutdown()
            throw error
        }
        await cleanRevert()
        try await app.asyncShutdown()
    }

    private func seedUser(_ app: Application) async throws -> UUID {
        let user = User(email: "owner@example.com", name: "Owner")
        try await user.create(on: app.db)
        return try user.requireID()
    }

    private struct ScopeConstraint: Decodable, Equatable {
        let definition: String
        let validated: Bool
    }

    private func scopeConstraint(_ sql: any SQLDatabase) async throws -> ScopeConstraint? {
        try await sql.raw("""
            SELECT pg_get_constraintdef(oid) AS definition, convalidated AS validated
            FROM pg_constraint
            WHERE conrelid = 'tokens'::regclass AND conname = 'token_scopes_known'
            """).first(decoding: ScopeConstraint.self)
    }

    func testRejectedRevertPreservesExpandedConstraintAndRows() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app)
            let token = try Token(userID: userID, name: "canonical", tokenHash: String(repeating: "d", count: 64), scopes: [.packageRead])
            try await token.create(on: app.db)
            let id = try token.requireID()
            let sql = app.db as! any SQLDatabase
            let before = try await self.scopeConstraint(sql)
            XCTAssertNotNil(before)
            await XCTAssertThrowsErrorAsync(try await WidenTokenScopeCheck().revert(on: app.db)) { error in
                let detail = String(reflecting: error)
                XCTAssertTrue(detail.contains("23514") && detail.contains("token_scopes_known"))
            }
            let after = try await self.scopeConstraint(sql)
            XCTAssertEqual(after, before)
            await XCTAssertThrowsErrorAsync(try await sql.raw("UPDATE tokens SET scopes = \(bind: "package:delete") WHERE id = \(bind: id)").run()) { error in
                let detail = String(reflecting: error)
                XCTAssertTrue(detail.contains("23514") && detail.contains("token_scopes_known"))
            }
            let row = try await Token.find(id, on: app.db)
            XCTAssertEqual(row?.scopesRaw, "package:read")
            try await Token(userID: userID, name: "still-valid", tokenHash: String(repeating: "e", count: 64), scopes: [.packagePublish]).create(on: app.db)
        }
    }

    func testRejectedPreparePreservesPriorNotValidConstraintAndRows() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app)
            let id = UUID()
            let sql = app.db as! any SQLDatabase
            // Simulate an imported pre-existing row behind a NOT VALID prior constraint.
            try await sql.raw("ALTER TABLE tokens DROP CONSTRAINT token_scopes_known").run()
            try await sql.raw("""
                INSERT INTO tokens (id, user_id, name, token_hash, scopes)
                VALUES (\(bind: id), \(bind: userID), 'imported', \(bind: String(repeating: "f", count: 64)), 'unknown')
                """).run()
            try await sql.raw("ALTER TABLE tokens ADD CONSTRAINT token_scopes_known CHECK (scopes = 'read') NOT VALID").run()
            let before = try await self.scopeConstraint(sql)
            XCTAssertEqual(before?.validated, false)
            await XCTAssertThrowsErrorAsync(try await WidenTokenScopeCheck().prepare(on: app.db)) { error in
                let detail = String(reflecting: error)
                XCTAssertTrue(detail.contains("23514") && detail.contains("token_scopes_known"))
            }
            let after = try await self.scopeConstraint(sql)
            XCTAssertEqual(after, before)
            await XCTAssertThrowsErrorAsync(try await sql.raw("UPDATE tokens SET scopes = 'package:read' WHERE id = \(bind: id)").run()) { error in
                let detail = String(reflecting: error)
                XCTAssertTrue(detail.contains("23514") && detail.contains("token_scopes_known"))
            }
            let row = try await Token.find(id, on: app.db)
            XCTAssertEqual(row?.scopesRaw, "unknown")
        }
    }

    func testLegacyDowngradeAndSubsequentUpgradePreserveAllowedScopes() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app)
            let token = try Token(userID: userID, name: "legacy", tokenHash: String(repeating: "d", count: 64), scopes: [.read, .write])
            try await token.create(on: app.db)
            let id = try token.requireID()
            let sql = app.db as! any SQLDatabase
            try await WidenTokenScopeCheck().revert(on: app.db)
            let legacy = try await Token.find(id, on: app.db)
            XCTAssertEqual(legacy?.scopes, [.read, .write])
            await XCTAssertThrowsErrorAsync(try await sql.raw("UPDATE tokens SET scopes = 'package:read' WHERE id = \(bind: id)").run()) { error in
                let detail = String(reflecting: error)
                XCTAssertTrue(detail.contains("23514") && detail.contains("token_scopes_known"))
            }
            try await WidenTokenScopeCheck().prepare(on: app.db)
            try await sql.raw("UPDATE tokens SET scopes = 'package:read' WHERE id = \(bind: id)").run()
            let canonical = try await Token.find(id, on: app.db)
            XCTAssertEqual(canonical?.scopes, [.packageRead])
        }
    }

    /// 세분 스코프를 가진 토큰이 CHECK를 통과해 저장·재조회된다(확장이 적용됨).
    func testPhase4ScopesPersist() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app)
            let token = try Token(userID: userID, name: "ci",
                                  tokenHash: String(repeating: "a", count: 64),
                                  scopes: [.packagePublish, .packageRead, .orgRead])
            try await token.create(on: app.db)

            let fetched = try await Token.find(token.requireID(), on: app.db)
            XCTAssertNotNil(fetched)
            XCTAssertEqual(fetched?.scopes, [.packagePublish, .packageRead, .orgRead])
        }
    }

    /// 9개 스코프 전부를 콤마 목록으로 저장할 수 있다(정규식 union 검증).
    func testAllKnownScopesPersist() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app)
            let token = try Token(userID: userID, name: "all",
                                  tokenHash: String(repeating: "b", count: 64),
                                  scopes: TokenScope.allCases)
            try await token.create(on: app.db)
            XCTAssertEqual(token.scopes.count, TokenScope.allCases.count)
            XCTAssertEqual(TokenScope.allCases.count, 9)
        }
    }

    /// 알 수 없는 스코프 값은 raw INSERT로도 CHECK가 거부한다(확장이 너무 넓지 않음).
    func testUnknownScopeRejected() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app)
            let sql = app.db as! any SQLDatabase
            let hash = String(repeating: "c", count: 64)
            do {
                try await sql.raw("""
                    INSERT INTO tokens (id, user_id, name, token_hash, scopes)
                    VALUES (\(bind: UUID()), \(bind: userID), \(bind: "bad"), \(bind: hash), \(bind: "package:delete"))
                    """).run()
                XCTFail("알 수 없는 스코프가 token_scopes_known CHECK를 통과했다.")
            } catch {
                // 거부가 **다른** 제약(owner_required·token_hash_sha256)이 아니라 scope CHECK에서 났음을 확인한다.
                // PSQLError.description은 의도적으로 일반화돼 있어 reflection으로 serverInfo(constraint/SQLSTATE)를 본다.
                let detail = String(reflecting: error)
                XCTAssertTrue(detail.contains("token_scopes_known"),
                              "기대한 token_scopes_known CHECK 위반이 아님: \(detail)")
            }
        }
    }
}
