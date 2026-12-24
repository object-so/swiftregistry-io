import Crypto
import Fluent
import Foundation
@testable import RegistryAPI
import RegistryCore
import SQLKit
import XCTVapor

// Observe a specific blocker edge, not just another backend running similar SQL.
func waitForBlockedQuery(_ sql: any SQLDatabase, matching pattern: String, blockedBy blocker: Int? = nil) async throws -> Int {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while ContinuousClock.now < deadline {
        try await sql.raw("SELECT pg_stat_clear_snapshot()").run()
        if let row = try await sql.raw("""
            SELECT pid FROM pg_stat_activity
            WHERE datname = current_database() AND wait_event_type = 'Lock'
              AND query LIKE \(bind: pattern)
              AND COALESCE(\(bind: blocker)::int, pg_backend_pid()) = ANY(pg_blocking_pids(pid))
            """).first() {
            return try row.decode(column: "pid", as: Int.self)
        }
    }
    throw LockObservationError.waiterMissing(pattern)
}

private enum LockObservationError: Error {
    case waiterMissing(String)
}

final class OperatorTargetLockDBTests: OperatorDBTestCase {
    private enum Revocation: CaseIterable { case grant, session }

    func testRoleChangeRechecksAuthorityAfterBootstrapLock() async throws {
        try await withDB { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let target = try await self.login(app, tokens: tokens, origin: origin, role: .support)
            for revoke in Revocation.allCases {
                let action = OperatorSensitiveAction.changeRole(operatorID: target.id, role: .auditor, grant: true, reason: "Review")
                try await self.rejectAfterWait(app, tokens: tokens, origin: origin, action: action, revoke: revoke,
                    lock: "SELECT id FROM operator_bootstrap_state WHERE id = 1 FOR UPDATE",
                    waiter: "%FROM operator_bootstrap_state%FOR UPDATE%")
                let grants = try await OperatorGrant.query(on: app.db).filter(\.$account.$id == target.id).all()
                XCTAssertEqual(grants.map(\.role), [.support])
                XCTAssertNil(grants.first?.revokedAt)
                let session = try await OperatorSession.find(target.session.id, on: app.db)
                XCTAssertNil(try XCTUnwrap(session).revokedAt)
            }
        }
    }

    func testInvitationCancellationRechecksAuthorityAfterInvitationLock() async throws {
        try await withDB { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let issuer = try await self.login(app, tokens: tokens, origin: origin, role: .superadmin)
            let invitation = OperatorInvitation()
            invitation.$issuer.id = issuer.id
            invitation.email = "pending@external.example"
            invitation.role = .support
            invitation.tokenHash = tokens.generate().hash
            invitation.createdAt = Date()
            invitation.expiresAt = Date().addingTimeInterval(1800)
            try await invitation.create(on: app.db)
            let id = try invitation.requireID()
            for revoke in Revocation.allCases {
                try await self.rejectAfterWait(app, tokens: tokens, origin: origin, action: .cancelInvitation(id), revoke: revoke,
                    lock: "SELECT id FROM operator_invitations WHERE id = \(bind: id) FOR UPDATE",
                    waiter: "%FROM operator_invitations%FOR UPDATE%")
                let saved = try await OperatorInvitation.find(id, on: app.db)
                let pending = try XCTUnwrap(saved)
                XCTAssertNil(pending.cancelledAt)
                XCTAssertNil(pending.acceptedAt)
                XCTAssertEqual(pending.tokenHash, invitation.tokenHash)
            }
        }
    }

    private func rejectAfterWait(_ app: Application, tokens: TokenHasher, origin: OperatorOrigin,
        action: OperatorSensitiveAction, revoke: Revocation, lock: SQLQueryString, waiter: String) async throws {
        let (account, _, grant, passkey) = try await seedSession(app, now: Date(), email: "\(UUID())@external.example", role: .superadmin)
        let actor = try account.requireID()
        let key = P256.Signing.PrivateKey()
        let credentialID = Data(UUID().uuidString.utf8)
        let publicKey = key.publicKey.x963Representation
        passkey.credentialID = PasskeyController.base64(credentialID)
        passkey.publicKey = Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
            + publicKey.subdata(in: 1..<33) + Data([0x22, 0x58, 0x20]) + publicKey.subdata(in: 33..<65)
        try await passkey.update(on: app.db)
        // Replacing the seed key invalidates its session. Sign with the installed key in a fresh session.
        let token = tokens.generate()
        let session = OperatorSession()
        session.$account.id = actor
        session.tokenHash = token.hash
        session.authenticatedAt = Date()
        session.expiresAt = Date().addingTimeInterval(3600)
        session.idleExpiresAt = Date().addingTimeInterval(600)
        try await session.create(on: app.db)
        let proof = try await actionChallenge(app, tokens: tokens, origin: origin, session: token.plaintext, actorID: actor, action: action)
        let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: proof.0,
            origin: XCTUnwrap(URL(string: origin.origin)), counter: 1)
        let headers = operatorHeaders(tokens, origin: origin, binding: proof.1, session: token.plaintext, actorID: actor)
        let body = ActionBody(action: action, locale: "ko", credential: assertion.credential)
        let request = try await app.db.transaction { tx in
            let sql = try XCTUnwrap(tx as? any SQLDatabase)
            try await sql.raw("SET LOCAL statement_timeout = '15000ms'").run()
            let rows = try await sql.raw(lock).all()
            XCTAssertEqual(rows.count, 1)
            let task = Task {
                try await app.test(.POST, "api/operator/auth/action", headers: headers,
                    beforeRequest: { try $0.content.encode(body) },
                    afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
                return ()
            }
            _ = try await waitForBlockedQuery(sql, matching: waiter)
            switch revoke {
            case .grant:
                grant.revokedAt = Date()
                try await grant.update(on: tx)
            case .session:
                session.revokedAt = Date()
                try await session.update(on: tx)
            }
            return task
        }
        try await request.value
        let saved = try await OperatorSession.find(session.id, on: app.db)
        XCTAssertNotNil(saved?.revokedAt)
        let storedKey = try await OperatorPasskey.find(passkey.id, on: app.db)
        XCTAssertEqual(storedKey?.signCount, 0)
        let challenges = try await OperatorChallenge.query(on: app.db).filter(\.$account.$id == actor).count()
        XCTAssertEqual(challenges, 0)
        // Revocation has its own system audit. The only actor event must be the denial.
        let events = try await OperatorAuditEvent.query(on: app.db).filter(\.$actorID == actor).all()
        XCTAssertEqual(events.map(\.action), ["operator.action.denied"])
        XCTAssertEqual(events.first?.outcome, "denied")
        XCTAssertEqual(events.first?.subjectID, action.subjectID)
    }
}
