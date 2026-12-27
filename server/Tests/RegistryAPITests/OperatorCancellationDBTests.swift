import Crypto
import Fluent
import Foundation
@testable import RegistryAPI
import RegistryCore
import XCTVapor

struct LookupClient: TossClient {
    var environment = "test"
    var credentialID = "fixture-closure"
    let cipher = try! BillingKeyCipher(data: Data(repeating: 1, count: 32))
    let lookup: Result<TossPayment?, TossError>
    var onLookup: (@Sendable () async throws -> Void)?
    var onSubmit: (@Sendable (UUID) async throws -> TossPayment)?

    func payment(orderId: String) async throws -> TossPayment? {
        try await onLookup?()
        return try lookup.get()
    }

    func cancelOperatorPayment(paymentKey: String, operationID: UUID, amount: Int, expectedBalance: Int) async throws -> TossPayment {
        if let onSubmit { return try await onSubmit(operationID) }
        XCTFail("Unexpected provider submission")
        throw TossError.unavailable
    }

    func deleteBillingKey(_ billingKey: String) async throws { throw TossError.unavailable }
    func issueBillingKey(authKey: String, customerKey: String, idempotencyKey: String) async throws -> TossBillingKey { throw TossError.unavailable }
    func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> TossPayment { throw TossError.unavailable }
    func cancelPayment(paymentKey: String, orderId: String) async throws -> TossPayment { throw TossError.unavailable }
}

extension OperatorPersistenceDBTests {
    func verifyCancellationOutcomes(_ app: Application, org: UUID, tokens: TokenHasher, origin: OperatorOrigin,
        actor: UUID, session: String, key: P256.Signing.PrivateKey, credentialID: Data) async throws {
        typealias Service = OperatorPaymentCancellationService
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let order = "fixture-closure"
        let unavailable = LookupClient(lookup: .failure(.unavailable))
        app.tossClient = unavailable
        defer { app.tossClient = nil }
        let request = BillingReconciliation.Request(organizationID: org, orderID: order, amount: 900, orderName: "Review",
            customerKey: "fixture", encryptedKey: nil, environment: "test", credentialID: unavailable.credentialID,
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
        let attemptID = try attempt.requireID()
        func pending() async throws -> UUID {
            let row = OperatorPaymentCancellation()
            row.id = UUID()
            row.attemptID = attemptID
            row.actorID = actor
            row.amountWon = 100
            row.expectedBalanceWon = 900
            row.credentialID = unavailable.credentialID
            row.createdAt = now
            try await row.create(on: app.db)
            return try row.requireID()
        }
        let missing = OperatorSensitiveAction.closePaymentCancellation(operationID: UUID(), reason: "Review")
        let missingProof = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: missing)
        _ = try await finishSupplyChainAction(app, action: missing, challenge: missingProof, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 13, expected: .notFound)
        let id = try await pending()
        let duplicate = OperatorSensitiveAction.cancelPayment(attemptID: attemptID, amount: 100, expectedBalance: 900, reason: "Review")
        let proof = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: duplicate)
        _ = try await finishSupplyChainAction(app, action: duplicate, challenge: proof, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 14, expected: .conflict)
        func client(_ operation: UUID, _ status: String?) -> LookupClient {
            var receipt = TossPayment(paymentKey: "payment", orderId: order, mId: "merchant", currency: "KRW",
                type: "BILLING", method: "카드", totalAmount: 900, balanceAmount: status == "DONE" ? 800 : 900,
                status: status == "DONE" ? "PARTIAL_CANCELED" : "DONE")
            if let status {
                receipt.cancels = [.init(transactionKey: "tx", cancelReason: "sr_cancel_" + operation.uuidString.lowercased(),
                    cancelAmount: 100, cancelStatus: status)]
            }
            return LookupClient(lookup: .success(receipt))
        }
        let close = OperatorSensitiveAction.closePaymentCancellation(operationID: id, reason: "Reviewed")
        let stored = try await OperatorPaymentCancellation.find(id, on: app.db)
        let fresh = try XCTUnwrap(stored)
        fresh.createdAt = Date()
        try await fresh.update(on: app.db)
        let earlyProof = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: close)
        _ = try await finishSupplyChainAction(app, action: close, challenge: earlyProof, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 15, expected: .conflict)
        fresh.createdAt = now
        try await fresh.update(on: app.db)
        app.tossClient = LookupClient(credentialID: "rotated", lookup: .failure(.unavailable))
        let rotatedProof = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: close)
        _ = try await finishSupplyChainAction(app, action: close, challenge: rotatedProof, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 16, expected: .conflict)
        app.tossClient = unavailable
        let challenge = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: close)
        let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: challenge.0,
            origin: XCTUnwrap(URL(string: origin.origin)), counter: 17)
        try await app.test(.POST, "api/operator/auth/action",
            headers: operatorHeaders(tokens, origin: origin, binding: challenge.1, session: session, actorID: actor),
            beforeRequest: { try $0.content.encode(ActionBody(action: close, locale: "ko", credential: assertion.credential)) },
            afterResponse: { response async throws in
                XCTAssertEqual(response.status, .ok)
                let result = try response.content.decode(OperatorAuthController.ActionResult.self)
                XCTAssertEqual(result.operationID, id)
                XCTAssertEqual(result.paymentCancellationStatus, "pending")
            })
        let clear = client(id, nil)
        app.tossClient = clear
        try await app.test(.POST, "api/operator/auth/payment/reconcile",
            headers: operatorHeaders(tokens, origin: origin, session: session, actorID: actor),
            beforeRequest: { try $0.content.encode(["operationID": id.uuidString]) },
            afterResponse: { response async in XCTAssertEqual(response.status, .ok) })
        let deadline = now.addingTimeInterval(1800)
        let early = try await Service.close(id, actor: actor, database: app.db, client: clear, now: deadline.addingTimeInterval(-1), expiresAt: .distantFuture) { _ in true }
        XCTAssertEqual(early, .pending)
        for lookup in [unavailable, LookupClient(lookup: .success(nil)), client(id, "PENDING")] {
            let status = try await Service.close(id, actor: actor, database: app.db, client: lookup, now: deadline, expiresAt: .distantFuture) { _ in true }
            XCTAssertEqual(status, .pending)
        }
        let expired = try await Service.close(id, actor: actor, database: app.db, client: clear, now: deadline,
            expiresAt: .distantPast) { _ in
            XCTFail("An expired proof reached authorization")
            return true
        }
        XCTAssertEqual(expired, .pending)
        let stillPending = try await OperatorPaymentCancellation.find(id, on: app.db)
        XCTAssertNil(try XCTUnwrap(stillPending).completedAt)
        let closed = try await Service.close(id, actor: actor, database: app.db, client: clear, now: deadline, expiresAt: .distantFuture) { _ in true }
        XCTAssertEqual(closed, .rejected)
        let events = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == id).all()
        XCTAssertEqual(events.count, 5)
        let settled = try await BillingPaymentAttempt.find(attemptID, on: app.db)
        XCTAssertEqual(settled?.reconciliationPending, false)
        XCTAssertEqual(Set(events.map(\.action)), ["operator.action.denied", "operator.payment.reconciliation-requested",
            "operator.payment.cancellation-closure-requested", "operator.payment.cancellation-closed-unapplied"])
        let requested = try XCTUnwrap(events.first { $0.action == "operator.payment.cancellation-closure-requested" })
        XCTAssertEqual(requested.outcome, "pending")
        XCTAssertEqual(requested.reason, "Reviewed")
        let retry = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: close)
        _ = try await finishSupplyChainAction(app, action: close, challenge: retry, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 18, expected: .conflict)
        let late = client(id, "DONE")
        let replacement = try await pending()
        let rejected = try await Service.resolve(replacement, database: app.db, client: late) {
            XCTFail("Stale balance reached authorization")
            return true
        }
        XCTAssertEqual(rejected, .rejected)
        let saved = try await OperatorPaymentCancellation.find(replacement, on: app.db)
        XCTAssertEqual(saved?.rejected, true)
        XCTAssertNotNil(saved?.completedAt)
        let stale = try await BillingPaymentAttempt.find(attemptID, on: app.db)
        XCTAssertEqual(stale?.reconciliationPending, true)
        stale?.reconciliationPending = false
        try await stale?.update(on: app.db)
        let unapplied = try await pending()
        let staleClosure = try await Service.close(unapplied, actor: actor, database: app.db, client: late, now: deadline, expiresAt: .distantFuture) { _ in true }
        XCTAssertEqual(staleClosure, .rejected)
        let rescheduled = try await BillingPaymentAttempt.find(attemptID, on: app.db)
        XCTAssertEqual(rescheduled?.reconciliationPending, true)
        let applied = try await pending()
        let confirmed = try await Service.close(applied, actor: actor, database: app.db, client: client(applied, "DONE"),
            now: deadline, expiresAt: .distantPast) { _ in
            XCTFail("A confirmed payment must reconcile without closing it as unapplied")
            return false
        }
        XCTAssertEqual(confirmed, .providerConfirmed)
    }
}
