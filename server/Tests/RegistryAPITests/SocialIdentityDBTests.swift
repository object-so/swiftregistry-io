import XCTVapor
import Fluent
import FluentPostgresDriver
@testable import RegistryAPI
@testable import RegistryCore

final class SocialIdentityDBTests: XCTestCase {
    private func withDB(_ body: (Application, User, User) async throws -> Void) async throws {
        guard Environment.get("RUN_DB_INTEGRATION_TESTS") == "1", let url = Environment.get("DATABASE_URL") else {
            throw XCTSkip("Disposable social identity PostgreSQL tests are not enabled")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let first = User(email: "social-first@example.test", name: "First")
            let second = User(email: "social-second@example.test", name: "Second")
            try await first.create(on: app.db); try await second.create(on: app.db)
            try await body(app, first, second)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }

    private func rejected(_ operation: () async throws -> Void) async {
        do { try await operation(); XCTFail("Invalid social identity write succeeded") }
        catch {}
    }

    func testProviderSubjectCannotBeAttachedToAnotherUser() async throws {
        try await withDB { app, first, second in
            try await SocialIdentity(provider: .github, subject: "123", userID: first.requireID()).create(on: app.db)
            try await SocialIdentity(provider: .google, subject: "123", userID: second.requireID()).create(on: app.db)
            await self.rejected {
                try await SocialIdentity(provider: .github, subject: "123", userID: second.requireID()).create(on: app.db)
            }
            let rows = try await SocialIdentity.query(on: app.db).all()
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(rows.first { $0.provider == .github }?.$user.id, try first.requireID())
            XCTAssertEqual(rows.first { $0.provider == .google }?.$user.id, try second.requireID())
        }
    }

    func testDatabaseRejectsNonCanonicalRealmsAndInvalidSubjects() async throws {
        try await withDB { app, first, _ in
            for subject in ["", String(repeating: "s", count: 256), "control\u{0}subject"] {
                await self.rejected {
                    try await SocialIdentity(provider: .github, subject: subject, userID: first.requireID()).create(on: app.db)
                }
            }
            let wrongIssuer = SocialIdentity(provider: .google, subject: "123", userID: try first.requireID())
            wrongIssuer.issuer = "accounts.google.com"
            await self.rejected { try await wrongIssuer.create(on: app.db) }
            let count = try await SocialIdentity.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testAttemptStateIsUniqueAndRequiresHashedBindings() async throws {
        try await withDB { app, _, _ in
            func attempt(state: String, binding: String) -> SocialLoginAttempt {
                let row = SocialLoginAttempt()
                row.provider = .github; row.stateHash = state; row.bindingHash = binding
                row.context = Data([0xA5, 0xF1]); row.expiresAt = Date().addingTimeInterval(600)
                return row
            }
            let state = String(repeating: "a", count: 64), binding = String(repeating: "b", count: 64)
            try await attempt(state: state, binding: binding).create(on: app.db)
            await self.rejected { try await attempt(state: state, binding: binding).create(on: app.db) }
            await self.rejected { try await attempt(state: "plaintext-state", binding: binding).create(on: app.db) }
            await self.rejected { try await attempt(state: String(repeating: "c", count: 64), binding: "plaintext-binding").create(on: app.db) }
            let count = try await SocialLoginAttempt.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }

    func testDeletingUserCannotLeaveReusableIdentityOrDeleteAnotherUsersConnection() async throws {
        try await withDB { app, first, second in
            try await SocialIdentity(provider: .github, subject: "123", userID: first.requireID()).create(on: app.db)
            try await SocialIdentity(provider: .github, subject: "456", userID: second.requireID()).create(on: app.db)
            try await first.delete(on: app.db)
            let rows = try await SocialIdentity.query(on: app.db).all()
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows.first?.$user.id, try second.requireID())
            XCTAssertEqual(rows.first?.subject, "456")
        }
    }

    func testPasswordRecoveryRetiresOnlyRecoveredUsersProviderIdentities() async throws {
        try await withDB { app, first, second in
            try await SocialIdentity(provider: .github, subject: "123", userID: first.requireID()).create(on: app.db)
            try await SocialIdentity(provider: .google, subject: "456", userID: second.requireID()).create(on: app.db)
            let tokens = try TokenHasher(pepper: "social-recovery-fixture"), reset = tokens.generate()
            for user in [first, second] {
                let proof = AuthenticationChallenge()
                proof.$user.id = try user.requireID(); proof.tokenHash = tokens.generate().hash; proof.bindingHash = tokens.generate().hash
                proof.purpose = AccountChallengePurpose.socialLink.rawValue; proof.attempts = 1
                proof.expiresAt = Date().addingTimeInterval(300); proof.context = Data([1, 2, 3])
                try await proof.create(on: app.db)
            }
            let store = FluentAccountActionStore(database: app.db)
            try await store.issue(userID: first.requireID(), purpose: .passwordReset, tokenHash: reset.hash, targetEmail: first.email)
            let recovered = try await store.resetPassword(tokenHash: reset.hash, password: "recovered-social-password", passwordHasher: BcryptPasswordHasher(cost: 4))
            XCTAssertEqual(recovered, try first.requireID())
            let rows = try await SocialIdentity.query(on: app.db).all()
            let saved = try await User.find(first.requireID(), on: app.db)
            XCTAssertNotNil(saved?.passwordHash)
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows.first?.$user.id, try second.requireID())
            let challenges = try await AuthenticationChallenge.query(on: app.db).all()
            XCTAssertEqual(challenges.count, 1)
            XCTAssertEqual(challenges.first?.$user.id, try second.requireID())
        }
    }
}
