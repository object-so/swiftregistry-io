import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

final class AccountActionTokenDBTests: XCTestCase {
    private func withDB(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Account action PostgreSQL integration tests are not enabled.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            try await body(app)
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
    }

    func testFailedLateDDLLeavesNoPartialTableAndCanBeRetried() async throws {
        try await withDB { app in
            let migration = CreateAccountActionToken()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await migration.revert(on: app.db)
            try await sql.raw("CREATE TABLE account_action_collision_fixture (id UUID)").run()
            try await sql.raw("CREATE INDEX account_action_one_open_per_purpose ON account_action_collision_fixture (id)").run()
            do {
                try await migration.prepare(on: app.db)
                XCTFail("The late index-name collision must reject migration")
            } catch {
                XCTAssertTrue(String(reflecting: error).contains("account_action_one_open_per_purpose"), "Expected the injected late DDL collision")
            }
            let row = try await sql.raw("SELECT to_regclass('account_action_tokens')::text AS name").first()
            let name = try row?.decode(column: "name", as: String?.self)
            XCTAssertNil(name ?? nil, "Failed prepare must roll back table and CHECKs together")
            try await sql.raw("DROP TABLE account_action_collision_fixture").run()
            try await migration.prepare(on: app.db)
            let count = try await AccountActionToken.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testDatabaseRejectsHashPurposeAndLifetimeBypasses() async throws {
        try await withDB { app in
            let user = User(email: "fixture@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let issued = Date(timeIntervalSince1970: 1_800_000_000)
            for (hash, purpose, lifetime, constraint) in [
                ("synthetic-plaintext-fixture", "password_reset", 60.0, "account_action_hash"),
                (String(repeating: "b", count: 64), "unknown", 60.0, "account_action_purpose"),
                (String(repeating: "c", count: 64), "password_reset", 3601.0, "account_action_lifetime"),
                (String(repeating: "d", count: 64), "email_verification", 86401.0, "account_action_lifetime"),
            ] {
                do {
                    try await sql.raw("""
                        INSERT INTO account_action_tokens (id,user_id,purpose,token_hash,target_email,issued_at,expires_at)
                        VALUES (\(bind: UUID()),\(bind: userID),\(bind: purpose),\(bind: hash),
                                'fixture@example.com',\(bind: issued),\(bind: issued.addingTimeInterval(lifetime)))
                        """).run()
                    XCTFail("Invalid account action must fail at the database boundary")
                } catch {
                    XCTAssertTrue(String(reflecting: error).contains(constraint), "Expected the named account-action constraint")
                }
            }
            let count = try await AccountActionToken.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testOnlyOneOpenTokenPerUserAndPurposeAndOnlyHashIsStored() async throws {
        try await withDB { app in
            let user = User(email: "fixture@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            let now = Date()
            let hasher = try TokenHasher(pepper: "account-action-fixture-pepper")
            let first = hasher.generate()
            let token = try AccountActionToken(userID: userID, purpose: .passwordReset,
                                               tokenHash: first.hash, targetEmail: user.email,
                                               issuedAt: now, expiresAt: now.addingTimeInterval(3600))
            try await token.create(on: app.db)
            let second = try AccountActionToken(userID: userID, purpose: .passwordReset,
                                                tokenHash: hasher.generate().hash, targetEmail: user.email,
                                                issuedAt: now, expiresAt: now.addingTimeInterval(3600))
            do {
                try await second.create(on: app.db)
                XCTFail("Two open tokens for the same purpose must not persist")
            } catch { XCTAssertTrue(FluentTokenStore.isUniqueViolation(error)) }
            token.consumedAt = now
            try await token.update(on: app.db)
            try await second.create(on: app.db)
            let verification = try AccountActionToken(userID: userID, purpose: .emailVerification,
                                                      tokenHash: hasher.generate().hash, targetEmail: user.email,
                                                      issuedAt: now, expiresAt: now.addingTimeInterval(86400))
            try await verification.create(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let rows = try await sql.raw("SELECT row_to_json(t)::text AS value FROM account_action_tokens t").all()
            XCTAssertEqual(rows.count, 3)
            for row in rows {
                let text = try row.decode(column: "value", as: String.self)
                XCTAssertFalse(text.contains(first.plaintext), "Plaintext must not occur anywhere in a persisted row")
            }
            let saved = try await AccountActionToken.find(token.id, on: app.db)
            XCTAssertEqual(saved?.tokenHash, first.hash)
        }
    }
}
