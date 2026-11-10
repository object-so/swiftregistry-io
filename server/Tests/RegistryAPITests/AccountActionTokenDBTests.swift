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
            // Holder + two contenders + observer must all reach PostgreSQL, rather than queue on one connection.
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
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

    func testAdminOwnerCreationIsIdempotentAndRejectsDifferentRole() async throws {
        try await withDB { app in
            let created = try await AdminOwnerCreation.run(email: " REVIEWER@example.com ",
                organizationName: "Review", organizationSlug: "review", on: app.db)
            XCTAssertTrue(created)
            let users = try await User.query(on: app.db).all()
            let user = try XCTUnwrap(users.first)
            XCTAssertEqual(users.count, 1)
            XCTAssertEqual(user.email, "reviewer@example.com")
            XCTAssertNil(user.passwordHash)
            let organizations = try await Organization.query(on: app.db).all()
            XCTAssertEqual(organizations.count, 1)
            let organization = try XCTUnwrap(organizations.first)
            XCTAssertEqual(organization.name, "Review")
            let memberships = try await Membership.query(on: app.db).all()
            XCTAssertEqual(memberships.count, 1)
            let membership = try XCTUnwrap(memberships.first)
            XCTAssertEqual(membership.role, .owner)
            let proofs = try await AccountEmailVerification.query(on: app.db).all()
            XCTAssertEqual(proofs.count, 1)
            let proof = try XCTUnwrap(proofs.first)
            XCTAssertEqual(proof.email, user.email)
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events.first?.action, "admin.owner.created")
            let repeated = try await AdminOwnerCreation.run(email: user.email,
                organizationName: "Ignored rename", organizationSlug: "review", on: app.db)
            XCTAssertFalse(repeated)
            let usersAfter = try await User.query(on: app.db).all()
            let orgsAfter = try await Organization.query(on: app.db).all()
            let membersAfter = try await Membership.query(on: app.db).all()
            let proofsAfter = try await AccountEmailVerification.query(on: app.db).all()
            let eventsAfter = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(usersAfter.map(\.id), users.map(\.id))
            XCTAssertEqual(usersAfter.first?.updatedAt, user.updatedAt)
            XCTAssertEqual(orgsAfter.map(\.id), organizations.map(\.id))
            XCTAssertEqual(orgsAfter.first?.name, "Review")
            XCTAssertEqual(orgsAfter.first?.updatedAt, organization.updatedAt)
            XCTAssertEqual(membersAfter.map(\.id), memberships.map(\.id))
            XCTAssertEqual(proofsAfter.map(\.id), proofs.map(\.id))
            XCTAssertEqual(proofsAfter.first?.verifiedAt, proof.verifiedAt)
            XCTAssertEqual(eventsAfter.map(\.id), events.map(\.id))

            membership.role = .member
            try await membership.update(on: app.db)
            do {
                _ = try await AdminOwnerCreation.run(email: user.email,
                    organizationName: "Review", organizationSlug: "review", on: app.db)
                XCTFail("Existing non-owner membership must fail")
            } catch AdminOwnerCreationError.differentMembershipRole {}
            let unchanged = try await Membership.find(try membership.requireID(), on: app.db)
            XCTAssertEqual(unchanged?.role, .member)
            let auditCount = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(auditCount, 1)

            do {
                _ = try await AdminOwnerCreation.run(email: "intruder@example.com",
                    organizationName: "Review", organizationSlug: "review", on: app.db)
                XCTFail("An existing organization must not gain a new owner")
            } catch AdminOwnerCreationError.organizationOwnedElsewhere {}
            let intruder = try await User.query(on: app.db).filter(\.$email == "intruder@example.com").first()
            XCTAssertNil(intruder, "rolled back transaction must not leave the new user")
            let membershipCount = try await Membership.query(on: app.db).count()
            XCTAssertEqual(membershipCount, 1)

            let unverified = User(email: "unverified@example.com", name: "Unverified")
            try await unverified.create(on: app.db)
            do {
                _ = try await AdminOwnerCreation.run(email: unverified.email,
                    organizationName: "Fresh", organizationSlug: "fresh", on: app.db)
                XCTFail("An unverified pre-existing account must not become a verified owner")
            } catch AdminOwnerCreationError.unverifiedExistingUser {}
            let freshOrg = try await Organization.query(on: app.db).filter(\.$slug == "fresh").first()
            XCTAssertNil(freshOrg)
            let unverifiedProof = try await AccountEmailVerification.query(on: app.db).filter(\.$user.$id == unverified.requireID()).first()
            XCTAssertNil(unverifiedProof)
        }
    }

    private enum AccountAuditFailure: Error { case injected }
    private struct RejectAccountActionAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on database: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: database)
            if ["auth.password.reset", "auth.account_action.issued", "auth.email.verified"].contains(model.action) {
                throw AccountAuditFailure.injected
            }
        }
    }

    func testAdministratorResetWithoutMailPersistsHashAndConsumesOnlyOnce() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "administrator-reset-fixture")
            app.tokenHasher = tokens
            let passwords = BcryptPasswordHasher(cost: 4)
            let user = User(email: "admin-reset@example.com", name: "Administrator reset",
                            passwordHash: try await passwords.hash("before-reset-secret-fixture"))
            try await user.create(on: app.db)
            let link = try await administratorPasswordReset(app, email: " ADMIN-RESET@example.com ",
                                                            appOrigin: "https://app.example.com")
            XCTAssertEqual(link.path, "/ko/reset-password")
            let fragment = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.fragment)
            let plaintext = String(fragment.dropFirst("token=".count))
            let issued = try await AccountActionToken.query(on: app.db).first()
            let row = try XCTUnwrap(issued)
            XCTAssertEqual(row.tokenHash, tokens.hash(plaintext))
            XCTAssertNotEqual(row.tokenHash, plaintext)
            let store = FluentAccountActionStore(database: app.db)
            _ = try await store.resetPassword(tokenHash: tokens.hash(plaintext), password: "after-reset-secret-fixture", passwordHasher: passwords)
            do {
                _ = try await store.resetPassword(tokenHash: tokens.hash(plaintext), password: "again-reset-secret-fixture", passwordHasher: passwords)
                XCTFail("administrator reset link must be single-use")
            } catch AccountActionStoreError.invalidToken {}
        }
    }

    func testReissueAndResetAreSingleUseAndRevokeOnlyTheUsersSessions() async throws {
        try await withDB { app in
            let passwords = BcryptPasswordHasher(cost: 4)
            let oldHash = try await passwords.hash("before-reset-secret-fixture")
            let user = User(email: "reset@example.com", name: "Reset", passwordHash: oldHash)
            let other = User(email: "other@example.com", name: "Other", passwordHash: oldHash)
            try await user.create(on: app.db)
            try await other.create(on: app.db)
            let id = try user.requireID(), otherID = try other.requireID()
            let hasher = try TokenHasher(pepper: "reset-token-fixture-pepper")
            for owner in [id, id, otherID] {
                try await Session(userID: owner, tokenHash: hasher.generate().hash,
                                  expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            }
            let apiToken = try Token(userID: id, name: "fixture", tokenHash: hasher.generate().hash, scopes: [.read])
            try await apiToken.create(on: app.db)
            let first = hasher.generate(), second = hasher.generate(), verification = hasher.generate()
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let store = FluentAccountActionStore(database: app.db)
            try await store.issue(userID: id, purpose: .passwordReset, tokenHash: first.hash, targetEmail: user.email, clock: { now })
            try await store.issue(userID: id, purpose: .passwordReset, tokenHash: second.hash, targetEmail: user.email, clock: { now })
            try await store.issue(userID: id, purpose: .emailVerification, tokenHash: verification.hash, targetEmail: user.email, clock: { now })
            do {
                _ = try await store.resetPassword(tokenHash: first.hash, password: "after-reset-secret-fixture", passwordHasher: passwords, clock: { now })
                XCTFail("Superseded reset token must be rejected")
            } catch { XCTAssertEqual(error as? AccountActionStoreError, .invalidToken) }
            let resetUserID = try await store.resetPassword(tokenHash: second.hash, password: "after-reset-secret-fixture", passwordHasher: passwords, clock: { now })
            XCTAssertEqual(resetUserID, id)
            let saved = try await User.find(id, on: app.db)
            let savedHash = try XCTUnwrap(saved?.passwordHash)
            let acceptsNew = try await passwords.verify("after-reset-secret-fixture", against: savedHash)
            let acceptsOld = try await passwords.verify("before-reset-secret-fixture", against: savedHash)
            XCTAssertTrue(acceptsNew)
            XCTAssertFalse(acceptsOld)
            let ownSessions = try await Session.query(on: app.db).filter(\.$user.$id == id).count()
            let otherSessions = try await Session.query(on: app.db).filter(\.$user.$id == otherID).count()
            XCTAssertEqual(ownSessions, 0)
            XCTAssertEqual(otherSessions, 1)
            let savedAPI = try await Token.find(apiToken.id, on: app.db)
            XCTAssertNil(savedAPI?.revokedAt)
            XCTAssertNotNil(savedAPI)
            let verifyRecord = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == verification.hash).first()
            XCTAssertNil(verifyRecord?.consumedAt)
            do {
                _ = try await store.resetPassword(tokenHash: second.hash, password: "after-reset-secret-fixture", passwordHasher: passwords, clock: { now })
                XCTFail("Consumed reset token must be rejected")
            } catch { XCTAssertEqual(error as? AccountActionStoreError, .invalidToken) }
            let resetAudits = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.password.reset").all()
            XCTAssertEqual(resetAudits.count, 1)
            XCTAssertEqual(resetAudits.first?.subject, id.uuidString)
        }
    }

    func testResetRejectsExpiredFutureWrongPurposeAndChangedEmailWithoutMutation() async throws {
        try await withDB { app in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let hasher = try TokenHasher(pepper: "reset-rejection-fixture-pepper")
            for scenario in 0..<4 {
                let user = User(email: "case\(scenario)@example.com", name: "Fixture", passwordHash: "unchanged-fixture-hash")
                try await user.create(on: app.db)
                let id = try user.requireID(), generated = hasher.generate()
                let purpose: AccountActionPurpose = scenario == 2 ? .emailVerification : .passwordReset
                let issued = scenario == 0 ? now.addingTimeInterval(-7200) : scenario == 1 ? now.addingTimeInterval(60) : now
                let token = try AccountActionToken(userID: id, purpose: purpose, tokenHash: generated.hash, targetEmail: user.email,
                                                   issuedAt: issued, expiresAt: issued.addingTimeInterval(3600))
                try await token.create(on: app.db)
                if scenario == 3 { user.email = "changed@example.com"; try await user.update(on: app.db) }
                try await Session(userID: id, tokenHash: hasher.generate().hash, expiresAt: now.addingTimeInterval(3600)).create(on: app.db)
                do {
                    _ = try await FluentAccountActionStore(database: app.db).resetPassword(tokenHash: generated.hash,
                        password: "reset-rejected-secret-fixture", passwordHasher: BcryptPasswordHasher(cost: 4), clock: { now })
                    XCTFail("Unusable reset token must be rejected")
                } catch { XCTAssertEqual(error as? AccountActionStoreError, .invalidToken) }
                let saved = try await User.find(id, on: app.db)
                let sessions = try await Session.query(on: app.db).filter(\.$user.$id == id).count()
                let savedToken = try await AccountActionToken.find(token.id, on: app.db)
                XCTAssertEqual(saved?.passwordHash, "unchanged-fixture-hash")
                XCTAssertEqual(sessions, 1)
                XCTAssertNil(savedToken?.consumedAt)
            }
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(audits, 0)
        }
    }

    func testAccountActionAuditFailureRollsBackReissueAndReset() async throws {
        for reissuing in [true, false] {
            try await withDB { app in
                let user = User(email: "rollback@example.com", name: "Fixture", passwordHash: "unchanged-fixture-hash")
                try await user.create(on: app.db)
                let id = try user.requireID(), now = Date(timeIntervalSince1970: 1_800_000_000)
                let hasher = try TokenHasher(pepper: "reset-rollback-fixture-pepper")
                let initial = hasher.generate(), replacement = hasher.generate()
                let store = FluentAccountActionStore(database: app.db)
                try await store.issue(userID: id, purpose: .passwordReset, tokenHash: initial.hash, targetEmail: user.email, clock: { now })
                try await Session(userID: id, tokenHash: hasher.generate().hash, expiresAt: now.addingTimeInterval(3600)).create(on: app.db)
                app.databases.middleware.use(RejectAccountActionAudit(), on: .psql)
                let failingStore = FluentAccountActionStore(database: app.db)
                do {
                    if reissuing {
                        try await failingStore.issue(userID: id, purpose: .passwordReset, tokenHash: replacement.hash, targetEmail: user.email, clock: { now })
                    } else {
                        _ = try await failingStore.resetPassword(tokenHash: initial.hash, password: "rollback-reset-secret-fixture", passwordHasher: BcryptPasswordHasher(cost: 4), clock: { now })
                    }
                    XCTFail("Required audit failure must abort the entire action")
                } catch { XCTAssertTrue(error is AccountAuditFailure) }
                let saved = try await User.find(id, on: app.db)
                let tokens = try await AccountActionToken.query(on: app.db).all()
                let sessions = try await Session.query(on: app.db).count()
                let resetAudits = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.password.reset").count()
                XCTAssertEqual(saved?.passwordHash, "unchanged-fixture-hash")
                XCTAssertEqual(tokens.count, 1)
                XCTAssertEqual(tokens.first?.tokenHash, initial.hash)
                XCTAssertNil(tokens.first?.consumedAt)
                XCTAssertEqual(sessions, 1)
                XCTAssertEqual(resetAudits, 0)
            }
        }
    }

    private final class ResetClock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date
        init(_ value: Date) { self.value = value }
        func now() -> Date { lock.withLock { value } }
        func advance(to next: Date) { lock.withLock { value = next } }
    }

    private static func waitForUserLockWaiters(_ expected: Int, on database: any Database) async throws -> Bool {
        let sql = database as! any SQLDatabase
        struct Count: Decodable { let count: Int }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            let row = try await sql.raw("""
                SELECT count(*) AS count FROM pg_stat_activity
                WHERE datname = current_database() AND pid <> pg_backend_pid()
                  AND wait_event_type = 'Lock' AND query LIKE '%users%FOR UPDATE%'
                """).first(decoding: Count.self)
            if row?.count == expected { return true }
            await Task.yield()
        }
        return false
    }

    func testTokenExpiringWhileWaitingForUserLockCannotBeConsumed() async throws {
        for purpose in AccountActionPurpose.allCases {
            try await withDB { app in
                let now = Date(timeIntervalSince1970: 1_800_000_000)
                let clock = ResetClock(now)
                let user = User(email: "expiry@example.com", name: "Fixture", passwordHash: "unchanged-fixture-hash")
                try await user.create(on: app.db)
                let id = try user.requireID()
                let hash = try TokenHasher(pepper: "reset-expiry-fixture-pepper").generate().hash
                let store = FluentAccountActionStore(database: app.db)
                try await store.issue(userID: id, purpose: purpose, tokenHash: hash, targetEmail: user.email, clock: { now })
                let (reset, waited) = try await app.db.transaction { holder in
                    let sql = holder as! any SQLDatabase
                    try await sql.raw("SELECT id FROM users WHERE id = \(bind: id) FOR UPDATE").run()
                    let reset = Task {
                        do {
                            if purpose == .passwordReset {
                                _ = try await store.resetPassword(tokenHash: hash, password: "expired-reset-secret-fixture",
                                    passwordHasher: BcryptPasswordHasher(cost: 4), clock: { clock.now() })
                            } else {
                                _ = try await store.verifyEmail(tokenHash: hash, clock: { clock.now() })
                            }
                            return "unexpected-success"
                        } catch { return String(describing: error) }
                    }
                    let waiting: Bool
                    do { waiting = try await Self.waitForUserLockWaiters(1, on: app.db) }
                    catch { waiting = false }
                    clock.advance(to: now.addingTimeInterval(purpose.maximumLifetime + 1))
                    return (reset, waiting)
                }
                let result = await reset.value
                XCTAssertTrue(waited)
                XCTAssertEqual(result, "invalidToken")
                let saved = try await User.find(id, on: app.db)
                let token = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == hash).first()
                XCTAssertEqual(saved?.passwordHash, "unchanged-fixture-hash")
                XCTAssertNil(token?.consumedAt)
            }
        }
    }

    func testConcurrentResetConsumesTokenOnce() async throws {
        try await withDB { app in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let user = User(email: "once@example.com", name: "Fixture", passwordHash: "before-fixture-hash")
            try await user.create(on: app.db)
            let id = try user.requireID()
            let hash = try TokenHasher(pepper: "reset-once-fixture-pepper").generate().hash
            let store = FluentAccountActionStore(database: app.db)
            try await store.issue(userID: id, purpose: .passwordReset, tokenHash: hash, targetEmail: user.email, clock: { now })
            let (tasks, waited) = try await app.db.transaction { holder in
                let sql = holder as! any SQLDatabase
                try await sql.raw("SELECT id FROM users WHERE id = \(bind: id) FOR UPDATE").run()
                let tasks = ["first-reset-secret-fixture", "second-reset-secret-fixture"].map { password in Task {
                    do {
                        _ = try await store.resetPassword(tokenHash: hash, password: password,
                            passwordHasher: BcryptPasswordHasher(cost: 4), clock: { now })
                        return "ok"
                    } catch { return String(describing: error) }
                } }
                let waiting: Bool
                do { waiting = try await Self.waitForUserLockWaiters(2, on: app.db) }
                catch { waiting = false }
                return (tasks, waiting)
            }
            var results: [String] = []
            for task in tasks { results.append(await task.value) }
            XCTAssertTrue(waited)
            XCTAssertEqual(results.sorted(), ["invalidToken", "ok"])
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.password.reset").count()
            XCTAssertEqual(audits, 1)
        }
    }

    func testConcurrentLoginAndResetLeaveNoSessionFromTheOldPassword() async throws {
        try await withDB { app in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let user = User(email: "login-reset@example.com", name: "Fixture", passwordHash: "before-fixture-hash")
            try await user.create(on: app.db)
            let id = try user.requireID(), hasher = try TokenHasher(pepper: "login-reset-fixture-pepper")
            let hash = hasher.generate().hash
            let store = FluentAccountActionStore(database: app.db)
            try await store.issue(userID: id, purpose: .passwordReset, tokenHash: hash, targetEmail: user.email, clock: { now })
            let (reset, login, waited) = try await app.db.transaction { holder in
                let sql = holder as! any SQLDatabase
                try await sql.raw("SELECT id FROM users WHERE id = \(bind: id) FOR UPDATE").run()
                let reset = Task {
                    do {
                        _ = try await store.resetPassword(tokenHash: hash, password: "concurrent-reset-secret-fixture",
                            passwordHasher: BcryptPasswordHasher(cost: 4), clock: { now })
                        return "ok"
                    } catch { return String(describing: error) }
                }
                let login = Task {
                    do {
                        _ = try await FluentSessionStore(database: app.db).createForLogin(.init(userID: id, tokenHash: hasher.generate().hash,
                            expiresAt: now.addingTimeInterval(3600)), expectedPasswordHash: "before-fixture-hash")
                        return "ok"
                    } catch { return String(describing: error) }
                }
                let waiting: Bool
                do { waiting = try await Self.waitForUserLockWaiters(2, on: app.db) }
                catch { waiting = false }
                return (reset, login, waiting)
            }
            let resetResult = await reset.value, loginResult = await login.value
            XCTAssertTrue(waited)
            XCTAssertEqual(resetResult, "ok")
            XCTAssertTrue(["ok", "credentialsChanged"].contains(loginResult))
            let sessions = try await Session.query(on: app.db).count()
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.password.reset").count()
            XCTAssertEqual(sessions, 0)
            XCTAssertEqual(audits, 1)
        }
    }

    func testMailpitReceivesPersistedActionLinksThatHTTPConsumesOnlyOnce() async throws {
        guard ProcessInfo.processInfo.environment["RUN_MAILPIT_INTEGRATION_TESTS"] == "1",
              let baseURL = ProcessInfo.processInfo.environment["MAILPIT_TEST_URL"] else {
            throw XCTSkip("Isolated Mailpit integration is not enabled.")
        }
        struct Address: Content { let Address: String }
        struct CapturedMessage: Content { let Text: String; let To: [Address] }
        try await withDB { app in
            let hasher = try TokenHasher(pepper: "mailpit-action-fixture-pepper"), passwords = BcryptPasswordHasher(cost: 4)
            let user = User(email: "mailpit-action@example.test", name: "Fixture", passwordHash: try await passwords.hash("mailpit-before-password-fixture"))
            try await user.create(on: app.db)
            let id = try user.requireID(), email = user.email
            try self.installRecoveryHTTP(app, hasher: hasher, passwords: passwords)
            let sender = try MailpitSender(baseURL: baseURL, from: "registry@example.test", environment: .testing)
            let delivery = AccountActionDelivery(actions: .init(database: app.db), tokens: hasher,
                links: try AccountActionLinks(appOrigin: "https://app.example.test"), send: { message in
                    // Synthetic test copy only; product mail copy and delivery admission remain unconfigured.
                    try await sender.send(to: message.recipient, subject: "Synthetic account action fixture", text: message.link.absoluteString)
                })
            for purpose in AccountActionPurpose.allCases {
                let session = hasher.generate()
                try await Session(userID: id, tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
                try await delivery.deliver(userID: id, email: email, purpose: purpose, locale: "ja")
                let received = try await app.client.get(URI(string: baseURL + "/api/v1/message/latest"))
                XCTAssertEqual(received.status, .ok)
                let message = try XCTUnwrap(try? received.content.decode(CapturedMessage.self))
                XCTAssertTrue(message.To.contains { $0.Address == email })
                let link = try XCTUnwrap(URL(string: message.Text.trimmingCharacters(in: .whitespacesAndNewlines)))
                XCTAssertTrue(link.host == "app.example.test")
                XCTAssertNil(link.query)
                XCTAssertTrue(link.path == (purpose == .passwordReset ? "/ja/reset-password" : "/ja/verify-email"))
                let fragment = try XCTUnwrap(link.fragment)
                XCTAssertTrue(fragment.hasPrefix("token="))
                let plaintext = String(fragment.dropFirst("token=".count))
                let before = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == hasher.hash(plaintext)).first()
                XCTAssertNotNil(before)
                XCTAssertNil(before?.consumedAt)
                let path = purpose == .passwordReset ? "password-reset" : "email-verification"
                for expected in [HTTPResponseStatus.noContent, .unprocessableEntity] {
                    try await app.test(.POST, "api/auth/" + path + "/confirm", beforeRequest: { req in
                        req.addCSRF(hasher: hasher)
                        try req.content.encode(["token": plaintext, "newPassword": "mailpit-after-password-fixture"])
                    }, afterResponse: { res async in
                        XCTAssertEqual(res.status, expected)
                        XCTAssertFalse(res.body.string.contains(plaintext))
                    })
                }
                if purpose == .emailVerification {
                    try await app.test(.GET, "api/auth/email-verification", headers: ["Cookie": "swr_session=" + session.plaintext]) { res async throws in
                        let status = try res.content.decode(AccountEmailVerificationStatus.self)
                        XCTAssertTrue(status.email == email)
                        XCTAssertNotNil(status.verifiedAt)
                    }
                }
            }
            let consumed = try await AccountActionToken.query(on: app.db).filter(\.$consumedAt != nil).count()
            XCTAssertEqual(consumed, 2)
        }
    }

    private struct SyntheticDeliveryFailure: Error, CustomStringConvertible {
        var description: String { "synthetic-secret-transport-error" }
    }

    func testDeliverySendsOnlyAfterTokenAndRequiredAuditCommit() async throws {
        try await withDB { app in
            let user = User(email: "delivery@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let id = try user.requireID(), email = user.email
            let hasher = try TokenHasher(pepper: "delivery-fixture-pepper")
            let store = FluentAccountActionStore(database: app.db)
            let delivery = AccountActionDelivery(actions: store, tokens: hasher,
                links: try AccountActionLinks(appOrigin: "https://app.example.com"), send: { message in
                    XCTAssertEqual(message.recipient, email)
                    XCTAssertEqual(message.locale, "ja")
                    let fragment = try XCTUnwrap(message.link.fragment)
                    XCTAssertTrue(fragment.hasPrefix("token="))
                    let plaintext = String(fragment.dropFirst("token=".count))
                    let row = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == hasher.hash(plaintext)).first()
                    XCTAssertNotNil(row)
                    XCTAssertNil(row?.consumedAt)
                    XCTAssertEqual(row?.purpose, message.purpose)
                    let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.account_action.issued").count()
                    XCTAssertGreaterThan(audits, 0)
                    let rows = try await (app.db as! any SQLDatabase).raw("SELECT row_to_json(t)::text AS payload FROM account_action_tokens t").all()
                    for row in rows {
                        let payload = try row.decode(column: "payload", as: String.self)
                        XCTAssertFalse(payload.contains(plaintext))
                        XCTAssertFalse(payload.contains(message.link.absoluteString))
                    }
                })
            for purpose in AccountActionPurpose.allCases {
                try await delivery.deliver(userID: id, email: email, purpose: purpose, locale: "ja")
            }
            let open = try await AccountActionToken.query(on: app.db).filter(\.$consumedAt == nil).count()
            XCTAssertEqual(open, 2)
        }
    }

    func testFailedDeliveryInvalidatesCommittedTokenAndSanitizesError() async throws {
        try await withDB { app in
            let user = User(email: "failed-delivery@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let id = try user.requireID(), store = FluentAccountActionStore(database: app.db)
            let delivery = AccountActionDelivery(actions: store, tokens: try TokenHasher(pepper: "failed-delivery-fixture-pepper"),
                links: try AccountActionLinks(appOrigin: "https://app.example.com"), send: { _ in throw SyntheticDeliveryFailure() })
            for purpose in AccountActionPurpose.allCases {
                do {
                    try await delivery.deliver(userID: id, email: user.email, purpose: purpose, locale: "en")
                    XCTFail("Transport failure must be reported")
                } catch {
                    XCTAssertEqual(error as? AccountActionDeliveryError, .sendFailed)
                    XCTAssertFalse(String(describing: error).contains("synthetic-secret-transport-error"))
                }
            }
            let tokens = try await AccountActionToken.query(on: app.db).all()
            XCTAssertEqual(tokens.count, 2)
            XCTAssertTrue(tokens.allSatisfy { $0.consumedAt != nil })
        }
    }

    func testDeliveryCleanupFailureIsReportedWithoutTransportOrDatabaseDetails() async throws {
        try await withDB { app in
            let user = User(email: "cleanup-failure@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let id = try user.requireID()
            let delivery = AccountActionDelivery(actions: .init(database: app.db),
                tokens: try TokenHasher(pepper: "cleanup-failure-fixture-pepper"),
                links: try AccountActionLinks(appOrigin: "https://app.example.com"), send: { _ in
                    // Fixture-only fault: issuance is committed, but consuming any token now fails.
                    try await (app.db as! any SQLDatabase).raw("ALTER TABLE account_action_tokens ADD CONSTRAINT fixture_reject_delivery_cleanup CHECK (consumed_at IS NULL)").run()
                    throw SyntheticDeliveryFailure()
                })
            do {
                try await delivery.deliver(userID: id, email: user.email, purpose: .passwordReset, locale: "en")
                XCTFail("A failed cleanup must remain visible to the worker")
            } catch {
                XCTAssertEqual(error as? AccountActionDeliveryError, .cleanupFailed)
                XCTAssertFalse(String(describing: error).contains("synthetic-secret-transport-error"))
                XCTAssertFalse(String(describing: error).contains("fixture_reject_delivery_cleanup"))
            }
            let tokens = try await AccountActionToken.query(on: app.db).all()
            XCTAssertEqual(tokens.count, 1)
            XCTAssertNil(tokens.first?.consumedAt, "DB cleanup failure cannot be reported as token revocation")
        }
    }

    func testLateDeliveryFailureDoesNotInvalidateTheNewIssueOrOtherPurpose() async throws {
        for purpose in AccountActionPurpose.allCases {
            try await withDB { app in
                let user = User(email: "late-delivery@example.com", name: "Fixture")
                try await user.create(on: app.db)
                let id = try user.requireID(), email = user.email
                let store = FluentAccountActionStore(database: app.db), hasher = try TokenHasher(pepper: "late-delivery-fixture-pepper")
                let replacement = hasher.generate(), other = hasher.generate()
                let otherPurpose: AccountActionPurpose = purpose == .passwordReset ? .emailVerification : .passwordReset
                try await store.issue(userID: id, purpose: otherPurpose, tokenHash: other.hash, targetEmail: email)
                let delivery = AccountActionDelivery(actions: store, tokens: hasher,
                    links: try AccountActionLinks(appOrigin: "https://app.example.com"), send: { _ in
                        try await store.issue(userID: id, purpose: purpose, tokenHash: replacement.hash, targetEmail: email)
                        throw SyntheticDeliveryFailure()
                    })
                do {
                    try await delivery.deliver(userID: id, email: email, purpose: purpose, locale: "ko")
                    XCTFail("Late transport failure must be reported")
                } catch { XCTAssertEqual(error as? AccountActionDeliveryError, .sendFailed) }
                let current = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == replacement.hash).first()
                let preserved = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == other.hash).first()
                let tokens = try await AccountActionToken.query(on: app.db).all()
                XCTAssertNotNil(current)
                XCTAssertNil(current?.consumedAt)
                XCTAssertNotNil(preserved)
                XCTAssertNil(preserved?.consumedAt)
                XCTAssertEqual(tokens.count, 3)
                XCTAssertEqual(tokens.filter { $0.consumedAt != nil }.count, 1)
            }
        }
    }

    func testDeliveryNeverSendsIfLinkValidationOrRequiredIssuanceAuditFails() async throws {
        try await withDB { app in
            let user = User(email: "no-delivery@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let id = try user.requireID(), hasher = try TokenHasher(pepper: "no-delivery-fixture-pepper")
            let links = try AccountActionLinks(appOrigin: "https://app.example.com")
            let invalid = AccountActionDelivery(actions: .init(database: app.db), tokens: hasher, links: links,
                send: { _ in XCTFail("Invalid locale must not reach sender") })
            do {
                try await invalid.deliver(userID: id, email: user.email, purpose: .passwordReset, locale: "../en")
                XCTFail("Invalid locale must fail before issuance")
            } catch { XCTAssertEqual(error as? AccountActionDeliveryError, .invalidLocale) }
            app.databases.middleware.use(RejectAccountActionAudit(), on: .psql)
            let rejected = AccountActionDelivery(actions: .init(database: app.db), tokens: hasher, links: links,
                send: { _ in XCTFail("Failed issuance must not reach sender") })
            do {
                try await rejected.deliver(userID: id, email: user.email, purpose: .passwordReset, locale: "en")
                XCTFail("Required audit failure must abort issuance")
            } catch { XCTAssertEqual(error as? AccountActionDeliveryError, .persistenceFailed) }
            let tokens = try await AccountActionToken.query(on: app.db).count()
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(tokens, 0)
            XCTAssertEqual(audits, 0)
        }
    }

    private final class RecoveryAdmissions: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [AccountRecoveryAdmission] = []
        func append(_ value: AccountRecoveryAdmission) { lock.withLock { values.append(value) } }
        var all: [AccountRecoveryAdmission] { lock.withLock { values } }
    }

    private func installRecoveryHTTP(_ app: Application, hasher: TokenHasher, passwords: BcryptPasswordHasher,
                                     admissions: RecoveryAdmissions = RecoveryAdmissions()) throws {
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = hasher
        app.passwordHasher = passwords
        configureUserDirectory(app)
        configureSessionStore(app)
        configureAuditLog(app)
        app.accountRecoveryFactory = { req in
            FluentAccountRecoveryService(actions: .init(database: req.db), tokens: hasher, passwords: passwords,
                                         admit: { admissions.append($0) })
        }
        try app.register(collection: AuthController())
    }

    func testRecoveryHTTPResetRevokesSessionsAndRequiresNewPasswordLogin() async throws {
        try await withDB { app in
            let passwords = BcryptPasswordHasher(cost: 4), hasher = try TokenHasher(pepper: "http-reset-fixture-pepper")
            let oldPassword = "http-before-reset-fixture", newPassword = "http-after-reset-fixture"
            let user = User(email: "http-reset@example.com", name: "Fixture", passwordHash: try await passwords.hash(oldPassword))
            let other = User(email: "http-other@example.com", name: "Other")
            try await user.create(on: app.db)
            try await other.create(on: app.db)
            let id = try user.requireID(), otherID = try other.requireID(), oldSession = hasher.generate()
            for (owner, hash) in [(id, oldSession.hash), (id, hasher.generate().hash), (otherID, hasher.generate().hash)] {
                try await Session(userID: owner, tokenHash: hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            }
            let action = hasher.generate()
            try await FluentAccountActionStore(database: app.db).issue(userID: id, purpose: .passwordReset,
                tokenHash: action.hash, targetEmail: user.email)
            try self.installRecoveryHTTP(app, hasher: hasher, passwords: passwords)
            try await app.test(.POST, "api/auth/password-reset/confirm", beforeRequest: { req in
                req.headers.cookie = [SessionCookie.name: .init(string: oldSession.plaintext)]
                req.addCSRF(hasher: hasher)
                try req.content.encode(PasswordResetConfirm(token: action.plaintext, newPassword: newPassword))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
                XCTAssertEqual(res.body.readableBytes, 0)
                XCTAssertEqual(res.headers.setCookie?[SessionCookie.name]?.maxAge, 0)
                XCTAssertFalse(res.body.string.contains(action.plaintext))
            })
            let ownSessions = try await Session.query(on: app.db).filter(\.$user.$id == id).count()
            let otherSessions = try await Session.query(on: app.db).filter(\.$user.$id == otherID).count()
            XCTAssertEqual(ownSessions, 0)
            XCTAssertEqual(otherSessions, 1)
            try await app.test(.GET, "api/auth/me", headers: ["Cookie": "swr_session=" + oldSession.plaintext]) { res async in
                XCTAssertEqual(res.status, .unauthorized)
            }
            try await app.test(.POST, "api/auth/password-reset/confirm", beforeRequest: { req in
                req.addCSRF(hasher: hasher)
                try req.content.encode(PasswordResetConfirm(token: action.plaintext, newPassword: newPassword))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
            for (password, expected) in [(oldPassword, HTTPResponseStatus.unauthorized), (newPassword, .ok)] {
                try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                    req.addCSRF(hasher: hasher)
                    try req.content.encode(LoginRequest(email: user.email, password: password))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, expected)
                    if expected == .ok { XCTAssertNotNil(res.headers.setCookie?[SessionCookie.name]) }
                })
            }
            let resets = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.password.reset").count()
            XCTAssertEqual(resets, 1)
        }
    }

    func testRecoveryConfirmationHandlersPersistTheRequestSourceIP() async throws {
        for purpose in AccountActionPurpose.allCases {
            try await withDB { app in
                let passwords = BcryptPasswordHasher(cost: 4), hasher = try TokenHasher(pepper: "audit-ip-fixture-pepper")
                let user = User(email: "audit-ip@example.test", name: "Fixture")
                try await user.create(on: app.db)
                let id = try user.requireID(), token = hasher.generate()
                try self.installRecoveryHTTP(app, hasher: hasher, passwords: passwords)
                try await FluentAccountActionStore(database: app.db).issue(userID: id, purpose: purpose,
                    tokenHash: token.hash, targetEmail: user.email)
                let ip = purpose == .passwordReset ? "203.0.113.7" : "2001:db8::7"
                let path = purpose == .passwordReset ? "password-reset" : "email-verification"
                let req = Request(application: app, method: .POST, url: .init(path: "/api/auth/" + path + "/confirm"),
                    remoteAddress: try SocketAddress(ipAddress: ip, port: 4242), on: app.eventLoopGroup.next())
                if purpose == .passwordReset {
                    try req.content.encode(PasswordResetConfirm(token: token.plaintext, newPassword: "audit-ip-new-password-fixture"))
                } else {
                    try req.content.encode(EmailVerificationConfirm(token: token.plaintext))
                }
                let csrf = hasher.csrfToken(sessionToken: "", nonce: "fixture-nonce-012345678901234567890123456789")
                req.headers.cookie = [DashboardCSRF.cookieName(production: false): .init(string: csrf)]
                req.headers.replaceOrAdd(name: DashboardCSRF.header, value: csrf)
                try await app.asyncBoot()
                let response = try await app.responder.respond(to: req).get()
                XCTAssertEqual(response.status, .noContent)
                let action = purpose == .passwordReset ? "auth.password.reset" : "auth.email.verified"
                let event = try await AuditEvent.query(on: app.db).filter(\.$action == action).first()
                XCTAssertEqual(try XCTUnwrap(event).ip, ip)
            }
        }
    }

    func testRecoveryAuditDropsNonIPMetadataWithoutBlockingConfirmation() async throws {
        for raw in ["synthetic-not-an-ip", "203.0.113.7\0synthetic-secret", "2001:db8::7\n", String(repeating: "x", count: 46)] {
            try await withDB { app in
                let passwords = BcryptPasswordHasher(cost: 4), hasher = try TokenHasher(pepper: "audit-ip-invalid-fixture")
                let user = User(email: "audit-ip-invalid@example.test", name: "Fixture")
                try await user.create(on: app.db)
                let id = try user.requireID(), store = FluentAccountActionStore(database: app.db)
                for purpose in AccountActionPurpose.allCases {
                    let token = hasher.generate()
                    try await store.issue(userID: id, purpose: purpose, tokenHash: token.hash, targetEmail: user.email)
                    if purpose == .passwordReset {
                        _ = try await store.resetPassword(tokenHash: token.hash, password: "audit-ip-new-password-fixture",
                                                          passwordHasher: passwords, clientIP: raw)
                    } else { _ = try await store.verifyEmail(tokenHash: token.hash, clientIP: raw) }
                    let action = purpose == .passwordReset ? "auth.password.reset" : "auth.email.verified"
                    let event = try await AuditEvent.query(on: app.db).filter(\.$action == action).first()
                    XCTAssertNil(try XCTUnwrap(event).ip)
                }
            }
        }
    }

    func testRecoveryHTTPVerificationStatusIsCurrentEmailBoundAndCannotReplay() async throws {
        try await withDB { app in
            let passwords = BcryptPasswordHasher(cost: 4), hasher = try TokenHasher(pepper: "http-verify-fixture-pepper")
            let user = User(email: "http-verify@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let id = try user.requireID(), session = hasher.generate(), action = hasher.generate()
            try await Session(userID: id, tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            let admissions = RecoveryAdmissions()
            try self.installRecoveryHTTP(app, hasher: hasher, passwords: passwords, admissions: admissions)
            for email in [user.email, "missing-http@example.com"] {
                try await app.test(.POST, "api/auth/password-reset/request", beforeRequest: { req in
                    req.addCSRF(hasher: hasher)
                    try req.content.encode(PasswordResetRequest(email: email))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .accepted)
                    XCTAssertEqual(res.body.readableBytes, 0)
                    XCTAssertNil(res.headers.first(name: .setCookie))
                })
            }
            try await app.test(.POST, "api/auth/email-verification/request", beforeRequest: { req in
                req.headers.cookie = [SessionCookie.name: .init(string: session.plaintext)]
                req.addCSRF(hasher: hasher)
                try req.content.encode(["email": "ignored@example.com", "userID": UUID().uuidString])
            }, afterResponse: { res async in XCTAssertEqual(res.status, .accepted) })
            XCTAssertEqual(admissions.all, [.passwordReset(email: user.email), .passwordReset(email: "missing-http@example.com"), .emailVerification(userID: id)])
            let countBeforeIssue = try await AccountActionToken.query(on: app.db).count()
            XCTAssertEqual(countBeforeIssue, 0, "Admission fixture captures requests without issuing or sending mail")
            try await FluentAccountActionStore(database: app.db).issue(userID: id, purpose: .emailVerification,
                tokenHash: action.hash, targetEmail: user.email)
            try await app.test(.GET, "api/auth/email-verification", headers: ["Cookie": "swr_session=" + session.plaintext]) { res async throws in
                let status = try res.content.decode(AccountEmailVerificationStatus.self)
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(status.email, user.email)
                XCTAssertNil(status.verifiedAt)
            }
            for expected in [HTTPResponseStatus.noContent, .unprocessableEntity] {
                try await app.test(.POST, "api/auth/email-verification/confirm", beforeRequest: { req in
                    req.addCSRF(hasher: hasher)
                    try req.content.encode(EmailVerificationConfirm(token: action.plaintext))
                }, afterResponse: { res async in XCTAssertEqual(res.status, expected) })
            }
            try await app.test(.GET, "api/auth/email-verification", headers: ["Cookie": "swr_session=" + session.plaintext]) { res async throws in
                let status = try res.content.decode(AccountEmailVerificationStatus.self)
                XCTAssertEqual(res.status, .ok)
                XCTAssertNotNil(status.verifiedAt)
            }
            user.email = "http-changed@example.com"
            try await user.update(on: app.db)
            try await app.test(.GET, "api/auth/email-verification", headers: ["Cookie": "swr_session=" + session.plaintext]) { res async throws in
                let status = try res.content.decode(AccountEmailVerificationStatus.self)
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(status.email, user.email)
                XCTAssertNil(status.verifiedAt)
            }
            let sessions = try await Session.query(on: app.db).count()
            let verifies = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.email.verified").count()
            XCTAssertEqual(sessions, 1)
            XCTAssertEqual(verifies, 1)
        }
    }

    func testRecoveryHTTPRejectsExpiredAndCrossPurposeTokensWithoutMutation() async throws {
        for purpose in AccountActionPurpose.allCases {
            for expired in [true, false] {
                try await withDB { app in
                    let hasher = try TokenHasher(pepper: "http-rejected-fixture-pepper")
                    let user = User(email: "http-rejected@example.com", name: "Fixture", passwordHash: "unchanged-fixture-hash")
                    try await user.create(on: app.db)
                    let id = try user.requireID(), action = hasher.generate()
                    let tokenPurpose: AccountActionPurpose = expired ? purpose : (purpose == .passwordReset ? .emailVerification : .passwordReset)
                    let issued = Date().addingTimeInterval(expired ? -2 * tokenPurpose.maximumLifetime : -1)
                    let token = try AccountActionToken(userID: id, purpose: tokenPurpose, tokenHash: action.hash,
                        targetEmail: user.email, issuedAt: issued, expiresAt: issued.addingTimeInterval(tokenPurpose.maximumLifetime))
                    try await token.create(on: app.db)
                    try await Session(userID: id, tokenHash: hasher.generate().hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
                    try self.installRecoveryHTTP(app, hasher: hasher, passwords: BcryptPasswordHasher(cost: 4))
                    let path = purpose == .passwordReset ? "password-reset" : "email-verification"
                    try await app.test(.POST, "api/auth/" + path + "/confirm", beforeRequest: { req in
                        req.addCSRF(hasher: hasher)
                        try req.content.encode(["token": action.plaintext, "newPassword": "http-rejected-password-fixture"])
                    }, afterResponse: { res async in
                        XCTAssertEqual(res.status, .unprocessableEntity)
                        XCTAssertNil(res.headers.first(name: .setCookie))
                    })
                    let saved = try await User.find(id, on: app.db)
                    let savedToken = try await AccountActionToken.find(token.id, on: app.db)
                    let sessions = try await Session.query(on: app.db).count()
                    let proofs = try await AccountEmailVerification.query(on: app.db).count()
                    let audits = try await AuditEvent.query(on: app.db).count()
                    XCTAssertEqual(saved?.passwordHash, "unchanged-fixture-hash")
                    XCTAssertNil(savedToken?.consumedAt)
                    XCTAssertEqual(sessions, 1)
                    XCTAssertEqual(proofs, 0)
                    XCTAssertEqual(audits, 0)
                }
            }
        }
    }

    func testRecoveryHTTPAuditFailureRollsBackAndKeepsTheTokenUnconsumed() async throws {
        for purpose in AccountActionPurpose.allCases {
            try await withDB { app in
                let passwords = BcryptPasswordHasher(cost: 4), hasher = try TokenHasher(pepper: "http-rollback-fixture-pepper")
                let user = User(email: "http-rollback@example.com", name: "Fixture", passwordHash: "unchanged-fixture-hash")
                try await user.create(on: app.db)
                let id = try user.requireID(), action = hasher.generate(), session = hasher.generate()
                try await Session(userID: id, tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
                try await FluentAccountActionStore(database: app.db).issue(userID: id, purpose: purpose,
                    tokenHash: action.hash, targetEmail: user.email)
                app.databases.middleware.use(RejectAccountActionAudit(), on: .psql)
                try self.installRecoveryHTTP(app, hasher: hasher, passwords: passwords)
                let path = purpose == .passwordReset ? "password-reset" : "email-verification"
                try await app.test(.POST, "api/auth/" + path + "/confirm", beforeRequest: { req in
                    req.addCSRF(hasher: hasher)
                    try req.content.encode(["token": action.plaintext, "newPassword": "http-rollback-new-password-fixture"])
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                    XCTAssertNil(res.headers.first(name: .setCookie))
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                    XCTAssertFalse(res.body.string.contains(action.plaintext))
                })
                let saved = try await User.find(id, on: app.db)
                let token = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == action.hash).first()
                let proofs = try await AccountEmailVerification.query(on: app.db).count()
                let sessions = try await Session.query(on: app.db).count()
                let successAudits = try await AuditEvent.query(on: app.db).filter(\.$action == (purpose == .passwordReset ? "auth.password.reset" : "auth.email.verified")).count()
                XCTAssertEqual(saved?.passwordHash, "unchanged-fixture-hash")
                XCTAssertNil(token?.consumedAt)
                XCTAssertEqual(proofs, 0)
                XCTAssertEqual(sessions, 1)
                XCTAssertEqual(successAudits, 0)
            }
        }
    }

    func testVerificationStatusMatchesTheCurrentEmailAndSurvivesTokenCleanup() async throws {
        try await withDB { app in
            let user = User(email: "status@example.com", name: "Fixture")
            let other = User(email: "other-status@example.com", name: "Other")
            try await user.create(on: app.db)
            try await other.create(on: app.db)
            let id = try user.requireID(), otherID = try other.requireID()
            let store = FluentAccountActionStore(database: app.db)
            let initial = try await store.emailVerificationStatus(userID: id)
            XCTAssertEqual(initial?.email, user.email)
            XCTAssertNil(initial?.verifiedAt)
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            try await AccountEmailVerification(userID: otherID, email: other.email, verifiedAt: now).create(on: app.db)
            let unrelated = try await store.emailVerificationStatus(userID: id)
            XCTAssertNil(unrelated?.verifiedAt)
            let hash = try TokenHasher(pepper: "verification-status-fixture-pepper").generate().hash
            try await store.issue(userID: id, purpose: .emailVerification, tokenHash: hash, targetEmail: user.email, clock: { now })
            _ = try await store.verifyEmail(tokenHash: hash, clock: { now })
            try await AccountActionToken.query(on: app.db).delete()
            let verified = try await store.emailVerificationStatus(userID: id)
            XCTAssertEqual(verified?.email, "status@example.com")
            XCTAssertEqual(verified?.verifiedAt, now)
            user.email = "changed-status@example.com"
            try await user.update(on: app.db)
            let changed = try await store.emailVerificationStatus(userID: id)
            XCTAssertEqual(changed?.email, user.email)
            XCTAssertNil(changed?.verifiedAt)
            try await user.delete(on: app.db)
            let deleted = try await store.emailVerificationStatus(userID: id)
            XCTAssertNil(deleted)
        }
    }

    func testVerificationConsumesOnceWithoutChangingPasswordOrSessions() async throws {
        try await withDB { app in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let user = User(email: "verify@example.com", name: "Fixture", passwordHash: "unchanged-fixture-hash")
            try await user.create(on: app.db)
            let id = try user.requireID(), hasher = try TokenHasher(pepper: "verification-fixture-pepper")
            let first = hasher.generate(), second = hasher.generate(), reset = hasher.generate()
            let store = FluentAccountActionStore(database: app.db)
            try await Session(userID: id, tokenHash: hasher.generate().hash, expiresAt: now.addingTimeInterval(3600)).create(on: app.db)
            try await store.issue(userID: id, purpose: .emailVerification, tokenHash: first.hash, targetEmail: user.email, clock: { now })
            try await store.issue(userID: id, purpose: .emailVerification, tokenHash: second.hash, targetEmail: user.email, clock: { now })
            try await store.issue(userID: id, purpose: .passwordReset, tokenHash: reset.hash, targetEmail: user.email, clock: { now })
            for hash in [first.hash, reset.hash] {
                do { _ = try await store.verifyEmail(tokenHash: hash, clock: { now }); XCTFail("Only the current verification token is valid") }
                catch { XCTAssertEqual(error as? AccountActionStoreError, .invalidToken) }
            }
            let verifiedUserID = try await store.verifyEmail(tokenHash: second.hash, clock: { now })
            XCTAssertEqual(verifiedUserID, id)
            let proof = try await AccountEmailVerification.query(on: app.db).filter(\.$user.$id == id).first()
            XCTAssertEqual(proof?.email, user.email)
            XCTAssertEqual(proof?.verifiedAt, now)
            let saved = try await User.find(id, on: app.db)
            let sessions = try await Session.query(on: app.db).count()
            let resetRecord = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == reset.hash).first()
            XCTAssertEqual(saved?.passwordHash, "unchanged-fixture-hash")
            XCTAssertEqual(sessions, 1)
            XCTAssertNil(resetRecord?.consumedAt)
            do { _ = try await store.verifyEmail(tokenHash: second.hash, clock: { now }); XCTFail("Verification token replay must fail") }
            catch { XCTAssertEqual(error as? AccountActionStoreError, .invalidToken) }
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.email.verified").count()
            XCTAssertEqual(events, 1)
            try await AccountActionToken.query(on: app.db).delete()
            let retainedProofs = try await AccountEmailVerification.query(on: app.db).count()
            XCTAssertEqual(retainedProofs, 1, "Token cleanup must not erase a verified email proof")
        }
    }

    func testVerificationRejectsExpiredFutureAndChangedEmail() async throws {
        try await withDB { app in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let hasher = try TokenHasher(pepper: "verification-reject-fixture-pepper")
            for scenario in 0..<3 {
                let user = User(email: "verify\(scenario)@example.com", name: "Fixture")
                try await user.create(on: app.db)
                let id = try user.requireID(), hash = hasher.generate().hash
                let issued = scenario == 0 ? now.addingTimeInterval(-90000) : scenario == 1 ? now.addingTimeInterval(60) : now
                let token = try AccountActionToken(userID: id, purpose: .emailVerification, tokenHash: hash, targetEmail: user.email,
                                                   issuedAt: issued, expiresAt: issued.addingTimeInterval(86400))
                try await token.create(on: app.db)
                if scenario == 2 { user.email = "different@example.com"; try await user.update(on: app.db) }
                do { _ = try await FluentAccountActionStore(database: app.db).verifyEmail(tokenHash: hash, clock: { now }); XCTFail("Unusable verification must fail") }
                catch { XCTAssertEqual(error as? AccountActionStoreError, .invalidToken) }
                let savedToken = try await AccountActionToken.find(token.id, on: app.db)
                XCTAssertNil(savedToken?.consumedAt)
            }
            let proofs = try await AccountEmailVerification.query(on: app.db).count()
            XCTAssertEqual(proofs, 0)
        }
    }

    func testVerificationAuditFailureRollsBackNewAndExistingProof() async throws {
        for existing in [false, true] {
            try await withDB { app in
                let now = Date(timeIntervalSince1970: 1_800_000_000)
                let user = User(email: "current@example.com", name: "Fixture")
                try await user.create(on: app.db)
                let id = try user.requireID()
                if existing {
                    try await AccountEmailVerification(userID: id, email: "previous@example.com", verifiedAt: now.addingTimeInterval(-3600)).create(on: app.db)
                }
                let hash = try TokenHasher(pepper: "verification-rollback-fixture-pepper").generate().hash
                try await FluentAccountActionStore(database: app.db).issue(userID: id, purpose: .emailVerification,
                    tokenHash: hash, targetEmail: user.email, clock: { now })
                app.databases.middleware.use(RejectAccountActionAudit(), on: .psql)
                let failingStore = FluentAccountActionStore(database: app.db)
                do { _ = try await failingStore.verifyEmail(tokenHash: hash, clock: { now }); XCTFail("Required verification audit must be atomic") }
                catch { XCTAssertTrue(error is AccountAuditFailure) }
                let proofs = try await AccountEmailVerification.query(on: app.db).all()
                let token = try await AccountActionToken.query(on: app.db).filter(\.$tokenHash == hash).first()
                XCTAssertEqual(proofs.count, existing ? 1 : 0)
                if existing {
                    XCTAssertEqual(proofs.first?.email, "previous@example.com")
                    XCTAssertEqual(proofs.first?.verifiedAt, now.addingTimeInterval(-3600))
                }
                XCTAssertNil(token?.consumedAt)
            }
        }
    }

    func testConcurrentVerificationConsumesAndAuditsOnce() async throws {
        try await withDB { app in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let user = User(email: "verify-once@example.com", name: "Fixture")
            try await user.create(on: app.db)
            let id = try user.requireID(), hash = try TokenHasher(pepper: "verify-once-fixture-pepper").generate().hash
            let store = FluentAccountActionStore(database: app.db)
            try await store.issue(userID: id, purpose: .emailVerification, tokenHash: hash, targetEmail: user.email, clock: { now })
            let (tasks, waited) = try await app.db.transaction { holder in
                let sql = holder as! any SQLDatabase
                try await sql.raw("SELECT id FROM users WHERE id = \(bind: id) FOR UPDATE").run()
                let tasks = (0..<2).map { _ in Task {
                    do { _ = try await store.verifyEmail(tokenHash: hash, clock: { now }); return "ok" }
                    catch { return String(describing: error) }
                } }
                let waiting: Bool
                do { waiting = try await Self.waitForUserLockWaiters(2, on: app.db) }
                catch { waiting = false }
                return (tasks, waiting)
            }
            var results: [String] = []
            for task in tasks { results.append(await task.value) }
            XCTAssertTrue(waited)
            XCTAssertEqual(results.sorted(), ["invalidToken", "ok"])
            let proofs = try await AccountEmailVerification.query(on: app.db).count()
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.email.verified").count()
            XCTAssertEqual(proofs, 1)
            XCTAssertEqual(events, 1)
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
