import Crypto
import Fluent
import Foundation
@testable import RegistryAPI
import RegistryCore
import SQLKit
import XCTVapor

private actor ProviderCalls {
    private(set) var lookups = 0
    private(set) var submissions = 0
    func lookup() { lookups += 1 }
    func submit() { submissions += 1 }
}

private struct PaymentFixture: Sendable {
    let order = "fixture-authorization"
    let credential = "fixture-authorization-key"
    let calls = ProviderCalls()

    func seed(_ app: Application, organization: UUID? = nil) async throws -> UUID {
        let org: UUID
        if let organization {
            org = organization
        } else {
            let row = try Organization(name: "Payment fixture", slug: "payment-fixture")
            try await row.create(on: app.db)
            org = try row.requireID()
        }
        let now = Date(timeIntervalSince1970: 1_710_000_000)
        let request = BillingReconciliation.Request(organizationID: org, orderID: order, amount: 900, orderName: "Review",
            customerKey: "fixture", encryptedKey: nil, environment: "test", credentialID: credential,
            merchantID: "merchant", start: now, end: now.addingTimeInterval(3600), previousStart: now,
            previousEnd: now, renewal: false, actorID: nil, confirmationID: nil, invoiceID: nil,
            usageAuthorizationID: nil, startingCanceled: nil, createdAt: now, replayAllowed: false)
        let attempt = BillingPaymentAttempt()
        attempt.$organization.id = org
        attempt.orderID = order
        attempt.periodStart = now
        attempt.periodEnd = request.end
        attempt.environment = "test"
        attempt.amountWon = 900
        attempt.balanceWon = 900
        attempt.completed = true
        attempt.paymentStatus = "paid"
        attempt.reconciliationPending = false
        attempt.requestJSON = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        try await attempt.create(on: app.db)
        return try attempt.requireID()
    }

    func pending(_ app: Application, attempt: UUID, actor: UUID) async throws -> UUID {
        let row = OperatorPaymentCancellation()
        row.id = UUID()
        row.attemptID = attempt
        row.actorID = actor
        row.amountWon = 100
        row.expectedBalanceWon = 900
        row.credentialID = credential
        row.createdAt = Date()
        try await row.create(on: app.db)
        return try row.requireID()
    }

    func receipt(_ operation: UUID? = nil) -> TossPayment {
        var payment = TossPayment(paymentKey: "payment", orderId: order, mId: "merchant", currency: "KRW",
            type: "BILLING", method: "카드", totalAmount: 900, balanceAmount: operation == nil ? 900 : 800,
            status: operation == nil ? "DONE" : "PARTIAL_CANCELED")
        if let operation {
            payment.cancels = [.init(transactionKey: "tx", cancelReason: "sr_cancel_" + operation.uuidString.lowercased(),
                cancelAmount: 100, cancelStatus: "DONE")]
        }
        return payment
    }

    func client(_ operation: UUID? = nil, rotated: Bool = false, failing: Bool = false) -> LookupClient {
        LookupClient(credentialID: rotated ? "rotated" : credential, lookup: failing ? .failure(.unavailable) : .success(receipt(operation)),
            onLookup: { await calls.lookup() }, onSubmit: { _ in
                await calls.submit()
                throw TossError.unavailable
            })
    }
}

final class OperatorPaymentRouteDBTests: OperatorDBTestCase {
    private func assertForbidden(_ app: Application, tokens: TokenHasher, origin: OperatorOrigin, path: String, body: [String: String]) async throws {
        for role: OperatorRole in [.billing, .support, .auditor, .security, .operator] {
            let login = try await self.login(app, tokens: tokens, origin: origin, role: role)
            try await app.test(.POST, path, headers: login.headers, beforeRequest: { try $0.content.encode(body) },
                afterResponse: { res async in XCTAssertEqual(res.status, .forbidden, role.rawValue) })
        }
    }

    func testUnappliedClosureRechecksSessionAfterBillingLock() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let (actor, _, _, session, key, credentialID, plaintext) = try await self.signingOperator(app, tokens: tokens)
            let fixture = PaymentFixture()
            let attempt = try await fixture.seed(app)
            let payment = try await BillingPaymentAttempt.find(attempt, on: app.db)
            let org = try XCTUnwrap(payment).$organization.id
            let operation = try await fixture.pending(app, attempt: attempt, actor: actor)
            let pending = try await OperatorPaymentCancellation.find(operation, on: app.db)
            let row = try XCTUnwrap(pending)
            row.createdAt = Date().addingTimeInterval(-OperatorPaymentCancellationService.closureDelay - 1)
            try await row.update(on: app.db)
            app.tossClient = fixture.client()
            defer { app.tossClient = nil }

            let action = OperatorSensitiveAction.closePaymentCancellation(operationID: operation, reason: "Review")
            let proof = try await self.actionChallenge(app, tokens: tokens, origin: origin, session: plaintext, actorID: actor, action: action)
            let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: proof.0,
                origin: XCTUnwrap(URL(string: origin.origin)), counter: 1)
            let headers = self.operatorHeaders(tokens, origin: origin, binding: proof.1, session: plaintext, actorID: actor)
            let body = ActionBody(action: action, locale: "ko", credential: assertion.credential)
            let request = try await app.db.transaction { tx in
                let sql = try XCTUnwrap(tx as? any SQLDatabase)
                try await sql.raw("SET LOCAL statement_timeout = '15000ms'").run()
                try await BillingController.lock(org, on: tx)
                let task = Task {
                    try await app.test(.POST, "api/operator/auth/action", headers: headers,
                        beforeRequest: { try $0.content.encode(body) }, afterResponse: { response async throws in
                            XCTAssertEqual(response.status, .ok)
                            let result = try response.content.decode(OperatorAuthController.ActionResult.self)
                            XCTAssertEqual(result.operationID, operation)
                            XCTAssertEqual(result.paymentCancellationStatus, "pending")
                        })
                    return ()
                }
                _ = try await waitForBlockedQuery(sql, matching: "%pg_advisory_xact_lock(hashtext(%")
                session.revokedAt = Date()
                try await session.update(on: tx)
                return task
            }
            try await request.value
            let saved = try await OperatorPaymentCancellation.find(operation, on: app.db)
            XCTAssertNil(try XCTUnwrap(saved).completedAt)
            let audit = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == operation).all()
            XCTAssertEqual(audit.map(\.action), ["operator.payment.cancellation-closure-requested"])
            XCTAssertEqual(audit.first?.outcome, "pending")
            let lookups = await fixture.calls.lookups
            let submissions = await fixture.calls.submissions
            XCTAssertEqual(lookups, 1)
            XCTAssertEqual(submissions, 0)
        }
    }

    func testOperatorPaymentLookupRequiresSuperadminAndRecordsTheRead() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let fixture = PaymentFixture()
            let id = try await fixture.seed(app)
            app.tossClient = fixture.client()
            let path = "api/operator/auth/payment"
            try await self.assertForbidden(app, tokens: tokens, origin: origin, path: path, body: ["attemptID": id.uuidString])
            let admin = try await self.login(app, tokens: tokens, origin: origin, role: .superadmin)
            try await app.test(.POST, path, headers: admin.headers, beforeRequest: { try $0.content.encode(["attemptID": UUID().uuidString]) },
                afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            let before = try await self.events(app, "operator.payment.read")
            XCTAssertTrue(before.isEmpty)
            func lookup(enabled: Bool, pending: UUID? = nil) async throws {
                try await app.test(.POST, path, headers: admin.headers, beforeRequest: { try $0.content.encode(["attemptID": id.uuidString]) },
                    afterResponse: { res async throws in
                        XCTAssertEqual(res.status, .ok)
                        let summary = try res.content.decode(OperatorAuthController.OperatorPaymentSummary.self)
                        XCTAssertEqual(summary.attemptID, id)
                        XCTAssertEqual(summary.amountWon, 900)
                        XCTAssertEqual(summary.balanceWon, 900)
                        XCTAssertEqual(summary.paymentStatus, "paid")
                        XCTAssertFalse(summary.reconciliationPending)
                        XCTAssertEqual(summary.pendingOperationID, pending)
                        XCTAssertEqual(summary.cancellationEnabled, enabled)
                    })
            }
            try await lookup(enabled: true)
            let reads = try await self.events(app, "operator.payment.read")
            XCTAssertEqual(reads.count, 1)
            XCTAssertEqual(reads.first?.actorID, admin.id)
            XCTAssertEqual(reads.first?.subjectID, id)
            XCTAssertEqual(reads.first?.outcome, "success")
            app.tossClient = nil
            try await lookup(enabled: false)
            app.tossClient = fixture.client()
            let pending = try await fixture.pending(app, attempt: id, actor: admin.id)
            try await lookup(enabled: false, pending: pending)
            let saved = try await BillingPaymentAttempt.find(id, on: app.db)
            XCTAssertEqual(saved?.amountWon, 900)
            XCTAssertEqual(saved?.balanceWon, 900)
            XCTAssertEqual(saved?.paymentStatus, "paid")
            XCTAssertEqual(saved?.completed, true)
            XCTAssertEqual(saved?.reconciliationPending, false)
        }
    }

    func testOperatorPaymentReconcileRequiresSuperadminAndNeverResubmits() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let fixture = PaymentFixture()
            let attempt = try await fixture.seed(app)
            let admin = try await self.login(app, tokens: tokens, origin: origin, role: .superadmin)
            let id = try await fixture.pending(app, attempt: attempt, actor: admin.id)
            let path = "api/operator/auth/payment/reconcile"
            let requested = "operator.payment.reconciliation-requested"
            func reconcile(_ operation: UUID, expected: HTTPStatus?, result: String? = nil) async throws {
                try await app.test(.POST, path, headers: admin.headers,
                    beforeRequest: { try $0.content.encode(["operationID": operation.uuidString]) },
                    afterResponse: { res async throws in
                        let submissions = await fixture.calls.submissions
                        XCTAssertEqual(submissions, 0)
                        if let expected { XCTAssertEqual(res.status, expected) }
                        if let result {
                            let body = try res.content.decode(OperatorAuthController.ActionResult.self)
                            XCTAssertEqual(body.operationID, operation)
                            XCTAssertEqual(body.paymentCancellationStatus, result)
                        }
                    })
            }
            app.tossClient = fixture.client()
            try await self.assertForbidden(app, tokens: tokens, origin: origin, path: path, body: ["operationID": id.uuidString])
            app.tossClient = nil
            try await reconcile(id, expected: .serviceUnavailable)
            let before = try await self.events(app, requested)
            XCTAssertTrue(before.isEmpty)
            app.tossClient = fixture.client()
            let missing = UUID()
            try await reconcile(missing, expected: .notFound)
            let requests = try await self.events(app, requested)
            XCTAssertEqual(requests.map(\.subjectID), [missing])
            app.tossClient = fixture.client(rotated: true)
            try await reconcile(id, expected: .notFound)
            app.tossClient = fixture.client(failing: true)
            try await reconcile(id, expected: nil)
            let failedLookups = await fixture.calls.lookups
            XCTAssertEqual(failedLookups, 1)
            let unchanged = try await OperatorPaymentCancellation.find(id, on: app.db)
            XCTAssertNil(try XCTUnwrap(unchanged).completedAt)
            XCTAssertEqual(unchanged?.rejected, false)
            XCTAssertEqual(unchanged?.attemptID, attempt)
            XCTAssertEqual(unchanged?.actorID, admin.id)
            XCTAssertEqual(unchanged?.amountWon, 100)
            XCTAssertEqual(unchanged?.expectedBalanceWon, 900)
            XCTAssertEqual(unchanged?.credentialID, fixture.credential)
            app.tossClient = fixture.client()
            try await reconcile(id, expected: nil, result: "pending")
            let pending = try await OperatorPaymentCancellation.find(id, on: app.db)
            XCTAssertNil(try XCTUnwrap(pending).completedAt)
            app.tossClient = fixture.client(id)
            try await reconcile(id, expected: .ok, result: "provider_confirmed")
            let saved = try await OperatorPaymentCancellation.find(id, on: app.db)
            XCTAssertNotNil(saved?.completedAt)
            XCTAssertEqual(saved?.rejected, false)
            let payment = try await BillingPaymentAttempt.find(attempt, on: app.db)
            XCTAssertEqual(payment?.reconciliationPending, true)
            let confirmed = try await self.events(app, "operator.payment.cancellation-confirmed")
            XCTAssertEqual(confirmed.map(\.subjectID), [id])
            let lookups = await fixture.calls.lookups
            XCTAssertEqual(lookups, 3)
            app.tossClient = fixture.client()
            try await reconcile(id, expected: .ok, result: "provider_confirmed")
            let final = await fixture.calls.lookups
            let submitted = await fixture.calls.submissions
            XCTAssertEqual(final, lookups)
            XCTAssertEqual(submitted, 0)
        }
    }

    func testCustomerSessionCannotReachOperatorPaymentRoutes() async throws {
        try await withDB(includeReleases: true) { app in
            let (tokens, origin) = try self.installOperatorRoutes(app)
            let fixture = PaymentFixture()
            let attempt = try await fixture.seed(app)
            let operation = try await fixture.pending(app, attempt: attempt, actor: UUID())
            app.tossClient = fixture.client()
            let organization = try await Organization.query(on: app.db).first()
            let org = try XCTUnwrap(organization).requireID()
            let customer = try await DemotedOwnerWebhookDBTests.owner(app, org: org, tokens: tokens)
            let session = try XCTUnwrap(customer.headers.cookie?[SessionCookie.name]?.string)
            var customerCSRF = customer.headers
            customerCSRF.replaceOrAdd(name: .host, value: origin.authority)
            customerCSRF.replaceOrAdd(name: "Origin", value: origin.origin)
            // Valid operator CSRF proves that the session check, not the CSRF check, rejects the customer credential.
            var operatorCSRF = self.operatorHeaders(tokens, origin: origin)
            operatorCSRF.replaceOrAdd(name: "Cookie", value: "\(operatorCSRF.first(name: "Cookie")!); \(SessionCookie.name)=\(session)")
            let moved = self.operatorHeaders(tokens, origin: origin, session: session, actorID: customer.id)
            let audits = try await OperatorAuditEvent.query(on: app.db).count()
            for (path, body) in [("payment", ["attemptID": attempt.uuidString]), ("payment/reconcile", ["operationID": operation.uuidString])] {
                for (headers, status) in [(customerCSRF, HTTPStatus.forbidden), (operatorCSRF, .unauthorized), (moved, .unauthorized)] {
                    try await app.test(.POST, "api/operator/auth/" + path, headers: headers, beforeRequest: { try $0.content.encode(body) },
                        afterResponse: { res async in
                            XCTAssertEqual(res.status, status, path)
                            XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                            XCTAssertTrue(res.headers[.setCookie].isEmpty)
                            XCTAssertFalse(res.body.string.contains("amountWon"))
                        })
                }
            }
            let after = try await OperatorAuditEvent.query(on: app.db).count()
            XCTAssertEqual(after, audits)
            let lookups = await fixture.calls.lookups, submissions = await fixture.calls.submissions
            XCTAssertEqual(lookups, 0); XCTAssertEqual(submissions, 0)
            let saved = try await BillingPaymentAttempt.find(attempt, on: app.db)
            XCTAssertEqual(saved?.balanceWon, 900); XCTAssertEqual(saved?.reconciliationPending, false)
            let pending = try await OperatorPaymentCancellation.find(operation, on: app.db)
            XCTAssertNil(try XCTUnwrap(pending).completedAt)
        }
    }

    func testUnappliedCancellationStaysPendingAndBlocksASecondOperation() async throws {
        try await withDB(includeReleases: true) { app in
            let fixture = PaymentFixture()
            let attempt = try await fixture.seed(app)
            let actor = UUID()
            let id = try await fixture.pending(app, attempt: attempt, actor: actor)
            let client = fixture.client()
            func assertPending() async throws {
                let row = try await OperatorPaymentCancellation.find(id, on: app.db)
                XCTAssertNil(try XCTUnwrap(row).completedAt)
                XCTAssertEqual(row?.rejected, false)
                let saved = try await BillingPaymentAttempt.find(attempt, on: app.db)
                XCTAssertEqual(saved?.reconciliationPending, false)
                let confirmed = try await self.events(app, "operator.payment.cancellation-confirmed")
                let rejected = try await self.events(app, "operator.payment.cancellation-rejected-before-submit")
                let count = await fixture.calls.submissions
                XCTAssertTrue(confirmed.isEmpty)
                XCTAssertTrue(rejected.isEmpty)
                XCTAssertEqual(count, 1)
            }
            do {
                _ = try await OperatorPaymentCancellationService.resolve(id, database: app.db, client: client) { true }
                XCTFail("Submission failure must propagate")
            } catch TossError.unavailable {}
            try await assertPending()
            do {
                let status = try await OperatorPaymentCancellationService.resolve(id, database: app.db, client: client)
                XCTAssertEqual(status, .pending)
            } catch {
                try await assertPending()
                throw error
            }
            try await assertPending()
            do {
                _ = try await fixture.pending(app, attempt: attempt, actor: actor)
                XCTFail("Duplicate pending cancellation")
            } catch {
                XCTAssertTrue(FluentPublishStore.isUniqueViolation(error), "\(error)")
            }
            let row = try await OperatorPaymentCancellation.find(id, on: app.db)
            let original = try XCTUnwrap(row)
            original.completedAt = Date()
            try await original.update(on: app.db)
            let next = try await fixture.pending(app, attempt: attempt, actor: actor)
            XCTAssertNotEqual(next, id)
        }
    }
}

extension OperatorPersistenceDBTests {
    func verifySubmissionReauthorization(_ app: Application, org: UUID, tokens: TokenHasher, origin: OperatorOrigin,
        actor: UUID, session: String, key: P256.Signing.PrivateKey, credentialID: Data) async throws {
        let fixture = PaymentFixture()
        let attempt = try await fixture.seed(app, organization: org)
        let hash = tokens.hash(session)
        let existing = try await OperatorSession.query(on: app.db).filter(\.$tokenHash == hash).first()
        let saved = try XCTUnwrap(existing)
        let revoke: @Sendable () async throws -> Void = {
            saved.revokedAt = Date()
            try await saved.update(on: app.db)
        }
        defer { app.tossClient = nil }
        for duringSubmission in [false, true] {
            var client = fixture.client()
            client.onLookup = {
                await fixture.calls.lookup()
                if !duringSubmission { try await revoke() }
            }
            client.onSubmit = { id in
                await fixture.calls.submit()
                if duringSubmission { try await revoke() }
                return fixture.receipt(id)
            }
            app.tossClient = client
            let action = OperatorSensitiveAction.cancelPayment(attemptID: attempt, amount: 100, expectedBalance: 900, reason: "Review")
            let proof = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: action)
            let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: proof.0,
                origin: XCTUnwrap(URL(string: origin.origin)), counter: duringSubmission ? 20 : 19)
            var operation: UUID?
            try await app.test(.POST, "api/operator/auth/action",
                headers: operatorHeaders(tokens, origin: origin, binding: proof.1, session: session, actorID: actor),
                beforeRequest: { try $0.content.encode(ActionBody(action: action, locale: "ko", credential: assertion.credential)) },
                afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let result = try res.content.decode(OperatorAuthController.ActionResult.self)
                    XCTAssertEqual(result.paymentCancellationStatus, duringSubmission ? "provider_confirmed" : "rejected")
                    operation = result.operationID
                })
            let id = try XCTUnwrap(operation)
            let count = await fixture.calls.submissions
            let lookups = await fixture.calls.lookups
            XCTAssertEqual(lookups, duringSubmission ? 2 : 1)
            XCTAssertEqual(count, duringSubmission ? 1 : 0)
            let row = try await OperatorPaymentCancellation.find(id, on: app.db)
            XCTAssertEqual(row?.rejected, !duringSubmission)
            XCTAssertNotNil(row?.completedAt)
            let audit = try await events(app, duringSubmission ? "operator.payment.cancellation-confirmed" : "operator.payment.cancellation-rejected-before-submit")
            XCTAssertEqual(audit.filter { $0.subjectID == id }.count, 1)
            let payment = try await BillingPaymentAttempt.find(attempt, on: app.db)
            XCTAssertEqual(payment?.balanceWon, 900)
            XCTAssertEqual(payment?.reconciliationPending, duringSubmission)
            let revoked = try await OperatorSession.find(saved.id, on: app.db)
            XCTAssertNotNil(revoked?.revokedAt)
            saved.revokedAt = nil
            try await saved.update(on: app.db)
        }
        let operation = try await fixture.pending(app, attempt: attempt, actor: actor)
        let row = try await OperatorPaymentCancellation.find(operation, on: app.db)
        row?.createdAt = Date().addingTimeInterval(-OperatorPaymentCancellationService.closureDelay)
        try await row?.update(on: app.db)
        for revoked in [true, false] {
            var client = fixture.client()
            client.onLookup = { if revoked { try await revoke() } }
            app.tossClient = client
            let action = OperatorSensitiveAction.closePaymentCancellation(operationID: operation, reason: "Review")
            let proof = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: action)
            let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: proof.0,
                origin: XCTUnwrap(URL(string: origin.origin)), counter: revoked ? 21 : 22)
            try await app.test(.POST, "api/operator/auth/action",
                headers: operatorHeaders(tokens, origin: origin, binding: proof.1, session: session, actorID: actor),
                beforeRequest: { try $0.content.encode(ActionBody(action: action, locale: "ko", credential: assertion.credential)) },
                afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let result = try res.content.decode(OperatorAuthController.ActionResult.self)
                    XCTAssertEqual(result.paymentCancellationStatus, revoked ? "pending" : "rejected")
                })
            let closed = try await OperatorPaymentCancellation.find(operation, on: app.db)
            XCTAssertEqual(closed?.completedAt == nil, revoked)
            let audit = try await events(app, "operator.payment.cancellation-closed-unapplied")
            XCTAssertEqual(audit.filter { $0.subjectID == operation }.count, revoked ? 0 : 1)
            saved.revokedAt = nil
            try await saved.update(on: app.db)
        }
    }
}
