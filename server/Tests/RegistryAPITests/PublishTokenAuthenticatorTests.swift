import XCTVapor
import Fluent
import FluentPostgresDriver
@testable import RegistryAPI
@testable import RegistryCore

/// ``PublishTokenAuthenticator``의 DB 토큰 경로(Postgres 통합). 폐기(revoked_at)·만료 토큰이 인증 경로에서
/// 거부되는지 검증한다. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1` + `DATABASE_URL`이 없으면 XCTSkip.
final class PublishTokenAuthenticatorTests: XCTestCase {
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
                                  tokenHash: PublishTokenAuthenticator.sha256Hex(plaintext), scopes: [.write])
            try await token.create(on: app.db)

            let authenticator = PublishTokenAuthenticator(db: app.db, envToken: nil)

            // 활성 토큰 → 인증 성공(조직 귀속).
            let identity = try await authenticator.authenticate(bearer: plaintext)
            XCTAssertEqual(identity.organizationID, orgID)
            XCTAssertTrue(identity.hasScope(.write))

            // 폐기(revoked_at 설정) → 인증 거부.
            token.revokedAt = Date()
            try await token.update(on: app.db)
            await XCTAssertThrowsErrorAsync(try await authenticator.authenticate(bearer: plaintext)) { error in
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
                                  tokenHash: PublishTokenAuthenticator.sha256Hex(plaintext), scopes: [.write],
                                  expiresAt: Date().addingTimeInterval(-3600))
            try await token.create(on: app.db)
            let authenticator = PublishTokenAuthenticator(db: app.db, envToken: nil)
            await XCTAssertThrowsErrorAsync(try await authenticator.authenticate(bearer: plaintext)) { error in
                XCTAssertEqual(error as? AuthError, .expired)
            }
        }
    }
}
