import XCTVapor
import Fluent
import RegistryCore
import SQLKit
@testable import RegistryAPI

/// Explicitly coordinated with the live browser runner; never part of a product target.
final class RecoveryBrowserFixtureTests: XCTestCase {
    private actor Completion {
        var done = false
        var waiter: CheckedContinuation<Void, Never>?
        func wait() async {
            if done { return }
            await withCheckedContinuation { (value: CheckedContinuation<Void, Never>) in waiter = value }
        }
        func finish() { done = true; waiter?.resume(); waiter = nil }
    }
    private final class Admissions: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func reject() throws { lock.withLock { count += 1 }; throw Abort(.serviceUnavailable) }
        var attempts: Int { lock.withLock { count } }
    }

    func testLiveRecoveryConfirmationWithBrowser() async throws {
        guard Environment.get("RUN_RECOVERY_LIVE_TESTS") == "1" else {
            throw XCTSkip("Live browser fixture requires explicit orchestration.")
        }
        let runID = try XCTUnwrap(Environment.get("RECOVERY_LIVE_RUN_ID"))
        guard (12...32).contains(runID.utf8.count), runID.utf8.allSatisfy({ (97...102).contains($0) || (48...57).contains($0) }),
              let databaseURL = Environment.get("DATABASE_URL"),
              URL(string: databaseURL)?.lastPathComponent == "swiftregistry_test_recovery_live_" + runID,
              let appOrigin = Environment.get("RECOVERY_LIVE_APP_URL"),
              let mailpitURL = Environment.get("MAILPIT_TEST_URL") else { throw Abort(.badRequest) }
        let app = try await Application.make(.testing)
        let completion = Completion(), admissions = Admissions()
        var ownsSchema = false
        do {
            try await configure(app)
            struct Count: Decodable { let count: Int }
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let tables = try await sql.raw("SELECT count(*) AS count FROM information_schema.tables WHERE table_schema = 'public'").first(decoding: Count.self)
            guard tables?.count == 0 else { throw Abort(.conflict) }
            ownsSchema = true
            try await app.autoMigrate()
            let empty = try await User.query(on: app.db).count()
            guard empty == 0 else { throw Abort(.conflict) }
            let hasher = try XCTUnwrap(app.tokenHasher), passwords = BcryptPasswordHasher(cost: 4)
            app.passwordHasher = passwords
            let email = "recovery-live-" + runID + "@example.test"
            let user = User(email: email, name: "Recovery fixture", passwordHash: try await passwords.hash("recovery-live-before-password"))
            try await user.create(on: app.db)
            let id = try user.requireID()
            let sender = try MailpitSender(baseURL: mailpitURL, from: "registry@example.test", environment: app.environment)
            let delivery = AccountActionDelivery(actions: .init(database: app.db), tokens: hasher,
                links: try AccountActionLinks(appOrigin: appOrigin, production: false), send: { message in
                    // Synthetic fixture copy; this does not select or activate an admission/queue policy.
                    try await sender.send(to: message.recipient, subject: "Live recovery fixture " + message.purpose.rawValue,
                                          text: message.link.absoluteString)
                })
            for purpose in AccountActionPurpose.allCases {
                try await delivery.deliver(userID: id, email: email, purpose: purpose, locale: "en")
            }
            app.accountRecoveryFactory = { req in
                FluentAccountRecoveryService(actions: .init(database: req.db), tokens: hasher, passwords: passwords,
                    admit: { _ in try admissions.reject() })
            }
            app.get("api", "__recovery_fixture") { _ in
                ["fixture": "recovery-confirmation-only", "runID": runID]
            }
            app.post("api", "__recovery_fixture", "complete") { req async throws -> HTTPStatus in
                guard req.headers.first(name: "X-Recovery-Fixture") == runID else { throw Abort(.forbidden) }
                await completion.finish()
                return .noContent
            }
            try await app.server.start(address: .hostname("0.0.0.0", port: 8081))
            await completion.wait()
            await app.server.shutdown()
            let saved = try await User.find(id, on: app.db)
            let hash = try XCTUnwrap(saved?.passwordHash)
            let acceptsOld = try await passwords.verify("recovery-live-before-password", against: hash)
            let acceptsNew = try await passwords.verify("recovery-live-after-password", against: hash)
            XCTAssertFalse(acceptsOld)
            XCTAssertTrue(acceptsNew)
            let sessions = try await Session.query(on: app.db).filter(\.$user.$id == id).count()
            let tokens = try await AccountActionToken.query(on: app.db).filter(\.$user.$id == id).all()
            let proof = try await FluentAccountActionStore(database: app.db).emailVerificationStatus(userID: id)
            let resets = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.password.reset").count()
            let verifies = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.email.verified").count()
            XCTAssertEqual(sessions, 1)
            XCTAssertEqual(tokens.count, 2)
            XCTAssertTrue(tokens.allSatisfy { $0.consumedAt != nil })
            XCTAssertTrue(proof?.email == email)
            XCTAssertNotNil(proof?.verifiedAt)
            XCTAssertEqual(resets, 1); XCTAssertEqual(verifies, 1)
            XCTAssertEqual(admissions.attempts, 0, "This fixture proves confirmations, not request admission.")
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            await app.server.shutdown()
            if ownsSchema { try? await app.autoRevert() }
            try? await app.asyncShutdown()
            throw error
        }
    }
}
