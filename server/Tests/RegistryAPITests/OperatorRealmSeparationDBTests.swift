import Crypto
import Fluent
import Foundation
@testable import RegistryAPI
import RegistryCore
import SQLKit
import XCTVapor

final class OperatorRealmSeparationDBTests: OperatorDBTestCase {
    func testBothRealmCookiesResolveOnlyTheOperatorSessionOnOperatorRoutes() async throws {
        try await withDB { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let login = try await self.login(app, tokens: tokens, origin: origin, role: .superadmin)
            let account = try await OperatorAccount.find(login.id, on: app.db)
            let email = try XCTUnwrap(account).email
            let customer = User(email: "customer@example.com", name: "Customer")
            try await customer.create(on: app.db)
            let token = tokens.generate()
            try await Session(userID: customer.requireID(), tokenHash: token.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            let csrf = DashboardCSRF.token(hasher: tokens, session: token.plaintext)
            let cookie = try XCTUnwrap(login.headers.first(name: .cookie)) + "; swr_session=\(token.plaintext); swr_csrf=\(csrf)"
            var headers = login.headers
            headers.replaceOrAdd(name: .cookie, value: cookie)
            try await app.test(.GET, "api/operator/auth/me", headers: headers, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(try res.content.decode(OperatorAuthController.LoginResult.self).account.email, email)
            })
            var wrong = headers
            wrong.replaceOrAdd(name: .cookie, value: cookie.replacingOccurrences(of: login.plaintext, with: token.plaintext))
            try await app.test(.GET, "api/operator/auth/me", headers: wrong, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
            headers.replaceOrAdd(name: "X-CSRF-Token", value: csrf)
            try await app.test(.POST, "api/operator/auth/logout", headers: headers, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            let saved = try await OperatorSession.find(login.session.id, on: app.db)
            XCTAssertNil(try XCTUnwrap(saved).revokedAt)
            let customers = try await Session.query(on: app.db).count()
            let denials = try await self.events(app, "operator.context.denied")
            XCTAssertEqual(customers, 1)
            XCTAssertTrue(denials.isEmpty)
        }
    }

    func testOperatorRequestWaitsForTheAccountRowLock() async throws {
        try await withDB { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let login = try await self.login(app, tokens: tokens, origin: origin, role: .support)
            for revoke in [false, true] {
                let request = try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    try await sql.raw("SET LOCAL statement_timeout = '15000ms'").run()
                    _ = try await sql.raw("SELECT id FROM operator_accounts WHERE id = \(bind: login.id) FOR UPDATE").all()
                    let task = Task { [headers = login.headers] in
                        try await app.test(.GET, "api/operator/auth/me", headers: headers, afterResponse: { res async in
                            XCTAssertEqual(res.status, revoke ? .unauthorized : .ok)
                        })
                        return ()
                    }
                    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                    var observed = false
                    while ContinuousClock.now < deadline {
                        try await sql.raw("SELECT pg_stat_clear_snapshot()").run()
                        let waiter = try await sql.raw("""
                            SELECT pid FROM pg_stat_activity WHERE datname = current_database()
                              AND wait_event_type = 'Lock' AND query LIKE '%FROM operator_accounts%'
                              AND pg_backend_pid() = ANY(pg_blocking_pids(pid))
                            """).first()
                        if waiter != nil { observed = true; break }
                    }
                    XCTAssertTrue(observed)
                    if revoke {
                        login.grant.revokedAt = Date()
                        try await login.grant.update(on: tx)
                    }
                    return task
                }
                try await request.value
            }
            let saved = try await OperatorSession.find(login.session.id, on: app.db)
            XCTAssertNotNil(saved?.revokedAt)
        }
    }

    func testActionCompletionAfterGrantRevocationIsRejectedAtTheGuard() async throws {
        try await withDB { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            _ = try await self.login(app, tokens: tokens, origin: origin, role: .superadmin)
            let login = try await self.login(app, tokens: tokens, origin: origin, role: .superadmin)
            let action = OperatorSensitiveAction.exportAudit(reason: "Review")
            let proof = try await self.actionChallenge(app, tokens: tokens, origin: origin, session: login.plaintext,
                actorID: login.id, action: action)
            login.grant.revokedAt = Date()
            try await login.grant.update(on: app.db)
            _ = try await self.finishSupplyChainAction(app, action: action, challenge: proof, tokens: tokens, origin: origin,
                actor: login.id, session: login.plaintext, key: P256.Signing.PrivateKey(), credentialID: Data("fixture".utf8),
                counter: 1, expected: .unauthorized)
            let saved = try await OperatorSession.find(login.session.id, on: app.db)
            let challenges = try await OperatorChallenge.query(on: app.db).filter(\.$account.$id == login.id).count()
            let revoked = try await self.events(app, "operator.sessions.revoked")
            let denied = try await self.events(app, "operator.action.denied")
            XCTAssertNotNil(saved?.revokedAt)
            XCTAssertEqual(challenges, 0)
            XCTAssertEqual(revoked.filter { $0.subjectID == login.id }.count, 1)
            XCTAssertTrue(denied.isEmpty)
        }
    }
}
