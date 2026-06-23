import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentTokenStore``의 **Postgres 통합** 테스트. 해시만 저장·조직 스코프·멱등 폐기·교차 조직 격리, 그리고
/// **발급→인증→폐기→인증실패** 수용 기준(#48)을 실 DB로 검증한다. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1`
/// + `DATABASE_URL`이 없으면 XCTSkip.
final class FluentTokenStoreTests: XCTestCase {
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
        // canonical 스코프(package:*) 토큰을 만들면 `WidenTokenScopeCheck.revert`(좁은 CHECK 재추가)가 23514로
        // 실패해 스키마를 더럽힌다(narrowing 되돌림의 정상 동작). revert 전에 tokens를 비워 자가 격리한다.
        func cleanRevert() async {
            try? await Token.query(on: app.db).delete()
            try? await app.autoRevert()
        }
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            // 하드 리셋: 직전 run이 narrowing-revert 실패로 스키마를 남겼을 수 있어 재실행 멱등성을 보장한다.
            let sql = app.db as! any SQLDatabase
            try await sql.raw("DROP SCHEMA public CASCADE").run()
            try await sql.raw("CREATE SCHEMA public").run()
            try await app.autoMigrate()
            try await body(app)
        } catch {
            await cleanRevert(); try? await app.asyncShutdown(); throw error
        }
        await cleanRevert()
        try await app.asyncShutdown()
    }

    private func seedOrg(_ app: Application, slug: String) async throws -> UUID {
        let org = try Organization(name: slug, slug: slug)
        try await org.create(on: app.db)
        return try org.requireID()
    }

    func testCreatePersistsHashOnlyWithScopes() async throws {
        try await withDB { app in
            let orgID = try await self.seedOrg(app, slug: "acme")
            let store = FluentTokenStore(database: app.db)
            let hash = try Self.hasher().hash("plaintext-value")
            let summary = try await store.create(NewTokenRecord(
                organizationID: orgID, name: "ci", tokenHash: hash,
                scopes: [.packagePublish, .packageRead], expiresAt: nil))
            XCTAssertEqual(summary.scopes, [.packagePublish, .packageRead])

            // DB 행은 해시만 보관한다(소문자 64 hex). 평문 컬럼은 모델에 존재하지 않는다.
            let row = try await Token.find(summary.id, on: app.db)
            XCTAssertEqual(row?.tokenHash, hash)
            XCTAssertEqual(row?.tokenHash.count, 64)
            XCTAssertNil(row?.revokedAt)
        }
    }

    func testListIsOrgScopedNewestFirst() async throws {
        try await withDB { app in
            let acme = try await self.seedOrg(app, slug: "acme")
            let other = try await self.seedOrg(app, slug: "other")
            let store = FluentTokenStore(database: app.db)
            _ = try await store.create(NewTokenRecord(organizationID: acme, name: "first",
                tokenHash: try Self.hasher().hash("a"), scopes: [.packageRead], expiresAt: nil))
            _ = try await store.create(NewTokenRecord(organizationID: acme, name: "second",
                tokenHash: try Self.hasher().hash("b"), scopes: [.packageRead], expiresAt: nil))
            _ = try await store.create(NewTokenRecord(organizationID: other, name: "foreign",
                tokenHash: try Self.hasher().hash("c"), scopes: [.packageRead], expiresAt: nil))

            let list = try await store.list(organizationID: acme)
            XCTAssertEqual(list.count, 2, "타 조직 토큰은 제외")
            XCTAssertEqual(list.map(\.name), ["second", "first"], "created_at 내림차순")
        }
    }

    func testRevokeIsIdempotentAndCrossOrgIsolated() async throws {
        try await withDB { app in
            let acme = try await self.seedOrg(app, slug: "acme")
            let other = try await self.seedOrg(app, slug: "other")
            let store = FluentTokenStore(database: app.db)
            let summary = try await store.create(NewTokenRecord(organizationID: acme, name: "ci",
                tokenHash: try Self.hasher().hash("a"), scopes: [.packageRead], expiresAt: nil))

            // 폐기 → revoked_at 설정.
            try await store.revoke(id: summary.id, organizationID: acme)
            let revoked1 = try await Token.find(summary.id, on: app.db)?.revokedAt
            XCTAssertNotNil(revoked1)

            // 멱등: 재폐기해도 timestamp 보존.
            try await store.revoke(id: summary.id, organizationID: acme)
            let revoked2 = try await Token.find(summary.id, on: app.db)?.revokedAt
            XCTAssertEqual(revoked1, revoked2)

            // 교차 조직: 타 조직으로 폐기 시도 → notFound, 행 불변.
            await XCTAssertThrowsErrorAsync(try await store.revoke(id: summary.id, organizationID: other)) { error in
                XCTAssertEqual(error as? TokenStoreError, .notFound)
            }
        }
    }

    /// #48 수용 기준: 발급한 토큰으로 인증 성공 → 폐기 → 재인증 실패.
    func testEndToEndIssueAuthenticateRevoke() async throws {
        try await withDB { app in
            let orgID = try await self.seedOrg(app, slug: "acme")
            let store = FluentTokenStore(database: app.db)
            let generated = try Self.hasher().generate()   // (plaintext, hash)
            let summary = try await store.create(NewTokenRecord(organizationID: orgID, name: "ci",
                tokenHash: generated.hash, scopes: [.packagePublish], expiresAt: nil))

            // 같은 pepper의 인증기로 평문 인증 → 성공(조직 귀속).
            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: try Self.hasher(), envToken: nil)
            let identity = try await authenticator.authenticate(bearer: generated.plaintext, clientIP: nil)
            XCTAssertEqual(identity.organizationID, orgID)
            XCTAssertEqual(identity.tokenID, summary.id)

            // 폐기 후 재인증 → 거부.
            try await store.revoke(id: summary.id, organizationID: orgID)
            await XCTAssertThrowsErrorAsync(try await authenticator.authenticate(bearer: generated.plaintext, clientIP: nil)) { error in
                XCTAssertTrue(error is AuthError, "폐기된 토큰은 인증 거부")
            }
        }
    }
}
