import Crypto
import Fluent
import FluentPostgresDriver
import Foundation
import RegistryCore
import SQLKit
import XCTVapor
@testable import RegistryAPI

final class OperatorBootstrapDBTests: OperatorDBTestCase {
    func testRecoveryReplacesKeysAndConsumesLinkWithoutCreatingSession() async throws {
        try await withDisposableDatabase { app in
            let tokens = try TokenHasher(pepper: "recovery-disposable-fixture")
            let origin = try OperatorOrigin("https://admin.example.test", production: false)
            let store = OperatorBootstrapStore(database: app.db, tokens: tokens, origin: origin)
            app.tokenHasher = tokens
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            let email = "recovery@example.test"
            let bootstrap = try await store.issue(requestID: UUID(), email: email, targetID: nil,
                incidentID: "INIT", reason: "Fixture initial registration", authority: "Fixture", reissue: false)
            let target = try await self.enroll(app, tokens: tokens, origin: origin, token: bootstrap, keyID: "old")
            let session = OperatorSession()
            let now = Date()
            session.$account.id = target
            session.tokenHash = tokens.generate().hash
            session.authenticatedAt = now
            session.idleExpiresAt = now.addingTimeInterval(60)
            session.expiresAt = now.addingTimeInterval(120)
            try await session.create(on: app.db)
            let recovery = try await store.issue(requestID: UUID(), email: email, targetID: target,
                incidentID: "INC", reason: "Fixture lost key", authority: "Fixture", reissue: false)
            let recovered = try await self.enroll(app, tokens: tokens, origin: origin, token: recovery, keyID: "new")
            XCTAssertEqual(recovered, target)
            let keys = try await OperatorPasskey.query(on: app.db).filter(\.$account.$id == target).all()
            XCTAssertEqual(keys.map(\.credentialID), [PasskeyController.base64(Data("new".utf8))])
            let sessions = try await OperatorSession.query(on: app.db).filter(\.$account.$id == target).count()
            XCTAssertEqual(sessions, 0)
            do {
                _ = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                    .beginEnrollment(token: recovery, bindingHash: tokens.generate().hash)
                XCTFail("Completed recovery link was reusable")
            } catch OperatorInvitationStore.Failure.invalid {}
        }
    }

    func testFailedRecoveryKeepsExistingAccessAndLeavesLinkUsable() async throws {
        try await withDisposableDatabase { app in
            let tokens = try TokenHasher(pepper: "recovery-failure-fixture")
            let origin = try OperatorOrigin("https://admin.example.test", production: false)
            let store = OperatorBootstrapStore(database: app.db, tokens: tokens, origin: origin)
            app.tokenHasher = tokens
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            let email = "recovery-failure@example.test"
            let bootstrap = try await store.issue(requestID: UUID(), email: email, targetID: nil,
                incidentID: "INIT", reason: "Fixture initial registration", authority: "Fixture", reissue: false)
            let target = try await self.enroll(app, tokens: tokens, origin: origin, token: bootstrap, keyID: "old")
            let session = OperatorSession()
            let now = Date()
            session.$account.id = target
            session.tokenHash = tokens.generate().hash
            session.authenticatedAt = now
            session.idleExpiresAt = now.addingTimeInterval(60)
            session.expiresAt = now.addingTimeInterval(120)
            try await session.create(on: app.db)
            let requestID = UUID()
            let recovery = try await store.issue(requestID: requestID, email: email, targetID: target,
                incidentID: "INC", reason: "Fixture lost key", authority: "Fixture", reissue: false)

            func assertNothingRecovered(_ failure: String, denials: Int) async throws {
                let keys = try await OperatorPasskey.query(on: app.db).filter(\.$account.$id == target).all()
                XCTAssertEqual(keys.map(\.credentialID), [PasskeyController.base64(Data("old".utf8))], failure)
                let kept = try await OperatorSession.find(session.id, on: app.db)
                XCTAssertNotNil(kept, failure)
                XCTAssertNil(kept?.revokedAt, failure)
                let local = try await OperatorLocalEnrollment.find(requestID, on: app.db)
                XCTAssertNil(try XCTUnwrap(local).completedAt, failure)
                let invitation = try await OperatorInvitation.find(XCTUnwrap(local).$invitation.id, on: app.db)
                XCTAssertNil(try XCTUnwrap(invitation).acceptedAt, failure)
                let completed = try await OperatorAuditEvent.query(on: app.db)
                    .filter(\.$action == "operator.recovery.completed").count()
                XCTAssertEqual(completed, 0, failure)
                let denied = try await OperatorAuditEvent.query(on: app.db)
                    .filter(\.$action == "operator.enrollment.denied").count()
                XCTAssertEqual(denied, denials, failure)
            }

            _ = try await self.enroll(app, tokens: tokens, origin: origin, token: recovery, keyID: "foreign",
                                      signedOrigin: "https://other.example.test", expected: .unauthorized)
            try await assertNothingRecovered("rejected registration", denials: 1)

            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE operator_audit_events ADD CONSTRAINT fixture_no_recovery_audit CHECK (action <> 'operator.recovery.completed')").run()
            _ = try await self.enroll(app, tokens: tokens, origin: origin, token: recovery, keyID: "unaudited", expected: .unauthorized)
            try await assertNothingRecovered("audit failure", denials: 2)

            try await sql.raw("ALTER TABLE operator_audit_events DROP CONSTRAINT fixture_no_recovery_audit").run()
            _ = try await self.enroll(app, tokens: tokens, origin: origin, token: recovery, keyID: "new")
            let keys = try await OperatorPasskey.query(on: app.db).filter(\.$account.$id == target).all()
            XCTAssertEqual(keys.map(\.credentialID), [PasskeyController.base64(Data("new".utf8))])
        }
    }

    private struct EnrollmentBody: Content {
        let accountID: UUID
        let name: String
        let credential: PasskeyRealmFixture.Payload.Credential
    }

    private func enroll(_ app: Application, tokens: TokenHasher, origin: OperatorOrigin,
                        token: String, keyID: String, signedOrigin: String? = nil,
                        expected: HTTPResponseStatus = .created) async throws -> UUID {
        let binding = tokens.generate().plaintext
        let enrollment = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
            .beginEnrollment(token: token, bindingHash: OperatorAuthController.bindingHash(binding, tokens: tokens))
        let registration = try PasskeyRealmFixture.registration(key: P256.Signing.PrivateKey(),
            credentialID: Data(keyID.utf8), challenge: enrollment.challenge, origin: XCTUnwrap(URL(string: signedOrigin ?? origin.origin)))
        let csrf = OperatorCSRF.token(hasher: tokens, session: "")
        let headers: HTTPHeaders = ["Host": origin.authority, "Origin": origin.origin, "X-CSRF-Token": csrf,
            "Cookie": "swr_operator_csrf=\(csrf); swr_operator_challenge=\(binding)"]
        try await app.test(.POST, "api/operator/auth/invitation/complete", headers: headers,
            beforeRequest: { try $0.content.encode(EnrollmentBody(accountID: enrollment.accountID,
                name: "Recovery Fixture", credential: registration.credential)) },
            afterResponse: { response async in
                XCTAssertEqual(response.status, expected)
                XCTAssertFalse(response.headers[.setCookie].contains { $0.hasPrefix("swr_operator_session=") })
            })
        return enrollment.accountID
    }

    func testBootstrapClaimIsPermanentAndReissueInvalidatesOldCapabilities() async throws {
        try await withDisposableDatabase { app in
            let tokens = try TokenHasher(pepper: "bootstrap-disposable-fixture")
            let origin = try OperatorOrigin("https://admin.example.test", production: false)
            let store = OperatorBootstrapStore(database: app.db, tokens: tokens, origin: origin)
            let attempts = try await withThrowingTaskGroup(of: (UUID, String, String, String)?.self) { group in
                for index in 1...2 {
                    group.addTask {
                        let id = UUID()
                        let email = "operator-\(index)@external.example"
                        let incident = "INIT-\(index)"
                        do {
                            let token = try await store.issue(requestID: id, email: email, targetID: nil,
                                incidentID: incident, reason: "Competing request", authority: "Fixture", reissue: false)
                            return (id, email, incident, token)
                        } catch OperatorBootstrapStore.Failure.alreadyInitialized {
                            return nil
                        }
                    }
                }
                var winners: [(UUID, String, String, String)] = []
                for try await result in group {
                    if let result { winners.append(result) }
                }
                return winners
            }
            XCTAssertEqual(attempts.count, 1)
            let (requestID, email, incident, first) = try XCTUnwrap(attempts.first)
            let accountsBeforeVerification = try await OperatorAccount.query(on: app.db).count()
            XCTAssertEqual(accountsBeforeVerification, 0)
            do {
                _ = try await store.issue(requestID: UUID(), email: "second@external.example", targetID: nil,
                    incidentID: "INIT-2", reason: "Competing request", authority: "Fixture", reissue: false)
                XCTFail("Second bootstrap reopened a claimed installation")
            } catch OperatorBootstrapStore.Failure.alreadyInitialized {}
            let invitations = OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
            let enrollment = try await invitations.beginEnrollment(token: first, bindingHash: tokens.generate().hash)
            let account = try await OperatorAccount.find(enrollment.accountID, on: app.db)
            XCTAssertEqual(account?.state, .pending)
            let pendingGrants = try await OperatorGrant.query(on: app.db).count()
            XCTAssertEqual(pendingGrants, 0)
            let replacement = try await store.issue(requestID: requestID, email: email,
                targetID: nil, incidentID: incident, reason: "Lost private output", authority: "Fixture", reissue: true)
            XCTAssertNotEqual(first, replacement)
            let challengesAfterReissue = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertEqual(challengesAfterReissue, 0)
            do {
                _ = try await invitations.beginEnrollment(token: first, bindingHash: tokens.generate().hash)
                XCTFail("Reissued capability still works")
            } catch OperatorInvitationStore.Failure.invalid {}
            _ = try await invitations.beginEnrollment(token: replacement, bindingHash: tokens.generate().hash)
            do {
                try await CreateOperatorBootstrap().revert(on: app.db)
                XCTFail("Rollback erased permanent initialization")
            } catch {}
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            do {
                try await sql.raw("UPDATE operator_bootstrap_state SET initialized_at = NULL WHERE id = 1").run()
                XCTFail("Initialization was reset")
            } catch {}
            do {
                try await sql.raw("DELETE FROM operator_bootstrap_state").run()
                XCTFail("Initialization was deleted")
            } catch {}
            let records = try await OperatorLocalEnrollment.query(on: app.db).all()
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.generation, 2)
            let audit = try await sql.raw("""
                SELECT local_execution_evidence->>'reason' AS reason,
                       local_execution_evidence->>'generation' AS generation
                FROM operator_audit_events
                WHERE subject_id = \(bind: requestID) AND local_execution_evidence IS NOT NULL
                ORDER BY generation
                """).all()
            XCTAssertEqual(try audit.map { try $0.decode(column: "reason", as: String.self) },
                           ["Competing request", "Lost private output"])
            XCTAssertEqual(try audit.map { try $0.decode(column: "generation", as: String.self) }, ["1", "2"])
        }
    }

    func testRoleChangeReportsMissingTargetAndLastSuperadmin() async throws {
        try await withDisposableDatabase { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let actor = try await self.signingOperator(app, tokens: tokens)
            let pending = try OperatorAccount(email: "pending@external.example", name: "Pending")
            try await pending.create(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("""
                UPDATE operator_bootstrap_state
                SET initialized_at = CURRENT_TIMESTAMP, completed_at = CURRENT_TIMESTAMP, relying_party_id = \(bind: origin.relyingPartyID)
                WHERE id = 1
                """).run()
            let cases: [(OperatorSensitiveAction, HTTPResponseStatus)] = [
                (.changeRole(operatorID: UUID(), role: .support, grant: true, reason: "Review"), .notFound),
                (.changeRole(operatorID: try pending.requireID(), role: .support, grant: true, reason: "Review"), .notFound),
                (.changeRole(operatorID: actor.id, role: .superadmin, grant: false, reason: "Review"), .conflict)
            ]
            for (index, (action, expected)) in cases.enumerated() {
                let proof = try await self.actionChallenge(app, tokens: tokens, origin: origin, session: actor.plaintext,
                    actorID: actor.id, action: action)
                _ = try await self.finishSupplyChainAction(app, action: action, challenge: proof, tokens: tokens, origin: origin,
                    actor: actor.id, session: actor.plaintext, key: actor.key, credentialID: actor.credentialID,
                    counter: UInt32(index + 1), expected: expected)
            }
            let grants = try await OperatorGrant.query(on: app.db).all()
            XCTAssertEqual(grants.map(\.role), [.superadmin])
            XCTAssertNil(grants.first?.revokedAt)
            let outcomes = try await OperatorAuditEvent.query(on: app.db).all()
            XCTAssertEqual(outcomes.filter { $0.action == "operator.action.denied" }.count, 3)
            XCTAssertFalse(outcomes.contains { $0.action.hasPrefix("operator.role.") })
        }
    }

    func testConcurrentAuthorityRemovalsPreserveOneSuperadmin() async throws {
        try await withDisposableDatabase { app in
            let database = app.db
            let sql = try XCTUnwrap(database as? any SQLDatabase)
            let rp = "admin.example.test"
            let accounts = [UUID(), UUID()]
            for (index, id) in accounts.enumerated() {
                let account = try OperatorAccount(id: id, email: "root-\(index)@example.test", name: "Fixture")
                account.state = .active
                account.emailVerifiedAt = Date()
                try await account.create(on: database)
                let grant = OperatorGrant()
                grant.$account.id = id
                grant.role = .superadmin
                grant.createdAt = Date()
                try await grant.create(on: database)
                let key = OperatorPasskey()
                key.$account.id = id
                key.relyingPartyID = rp
                key.credentialID = id.uuidString
                key.publicKey = Data([1])
                key.signCount = 0
                key.name = "Fixture"
                key.createdAt = Date()
                try await key.create(on: database)
            }
            try await sql.raw("""
                UPDATE operator_bootstrap_state
                SET initialized_at = CURRENT_TIMESTAMP, completed_at = CURRENT_TIMESTAMP, relying_party_id = \(bind: rp)
                WHERE id = 1
                """).run()
            let successes = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    do {
                        try await sql.raw("UPDATE operator_accounts SET state = 'suspended' WHERE id = \(bind: accounts[0])").run()
                        return true
                    } catch { return false }
                }
                group.addTask {
                    do {
                        try await sql.raw("DELETE FROM operator_passkeys WHERE operator_id = \(bind: accounts[1])").run()
                        return true
                    } catch { return false }
                }
                var count = 0
                for await success in group where success { count += 1 }
                return count
            }
            XCTAssertEqual(successes, 1)
            let eligible = try await sql.raw("""
                SELECT a.id FROM operator_accounts a
                JOIN operator_grants g ON g.operator_id = a.id
                JOIN operator_passkeys k ON k.operator_id = a.id
                WHERE a.state = 'active' AND a.email_verified_at IS NOT NULL
                  AND g.role = 'superadmin' AND g.revoked_at IS NULL AND k.relying_party_id = \(bind: rp)
                """).all()
            XCTAssertEqual(eligible.count, 1)
        }
    }

    private func withDisposableDatabase(_ body: (Application) async throws -> Void) async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("Bootstrap tests require a disposable PostgreSQL with CREATE DATABASE permission.")
        }
        let raw = try XCTUnwrap(environment["DATABASE_URL"])
        var url = try XCTUnwrap(URLComponents(string: raw))
        let isCIService = environment["GITHUB_ACTIONS"] == "true" && url.host == "postgres"
            && url.port == 5432 && url.path.range(of: #"^/swiftregistry_ci_[0-9]+_[0-9]+$"#, options: .regularExpression) != nil
        guard isCIService || ["127.0.0.1", "localhost"].contains(url.host) else {
            XCTFail("DB integration was enabled without an approved disposable PostgreSQL endpoint.")
            return
        }
        let name = "operator_bootstrap_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let control = try await Application.make(.testing)
        let app = try await Application.make(.testing)
        do {
            try control.databases.use(.postgres(url: raw), as: .psql)
            let sql = try XCTUnwrap(control.db as? any SQLDatabase)
            try await sql.raw("CREATE DATABASE \(ident: name)").run()
            url.path = "/" + name
            try app.databases.use(.postgres(url: XCTUnwrap(url.string)), as: .psql)
            app.migrations.add(CreateOperatorAccounts())
            app.migrations.add(CreateOperatorBootstrap())
            app.migrations.add(AddOperatorAuditReason())
            try await app.autoMigrate()
            try await body(app)
            try await app.asyncShutdown()
            try await sql.raw("DROP DATABASE \(ident: name)").run()
            try await control.asyncShutdown()
        } catch {
            try? await app.asyncShutdown()
            if let sql = control.db as? any SQLDatabase {
                try? await sql.raw("DROP DATABASE IF EXISTS \(ident: name) WITH (FORCE)").run()
            }
            try? await control.asyncShutdown()
            throw error
        }
    }
}
