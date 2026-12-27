import Crypto
import Fluent
import Foundation
import PostgresNIO
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

final class TossBillingDBTests: XCTestCase {
    actor FakeToss: TossClient {
        nonisolated let environment: String
        nonisolated let credentialID: String
        init(credentialID: String = "synthetic-credential-v1", environment: String = "test") {
            self.credentialID = credentialID; self.environment = environment
        }
        nonisolated let cipher = try! BillingKeyCipher(data: Data(repeating: 7, count: 32))
        var deleted: [String] = []
        var deleteFails = false
        var onDelete: (@Sendable () async throws -> Void)?
        func setOnDelete(_ callback: @escaping @Sendable () async throws -> Void) { onDelete = callback }
        func setDeleteFails(_ value: Bool) { deleteFails = value }
        func deleteBillingKey(_ billingKey: String) async throws {
            deleted.append(billingKey)
            try await onDelete?()
            if deleteFails { throw TossError.unavailable }
        }
        var issueFails = false
        var chargeFails = false
        var orders: [String] = []
        var settledOrders: Set<String> = []
        var chargedAmounts: [String: Int] = [:]
        var lookups: [String] = []
        var lookupOverride: TossPayment?
        var refunds: [String] = []
        var loseResponse = false
        func setLoseResponse(_ value: Bool) { loseResponse = value }
        func setLookupOverride(_ value: TossPayment?) { lookupOverride = value }
        var onLookup: (@Sendable () async throws -> Void)?
        func setOnLookup(_ callback: @escaping @Sendable () async throws -> Void) { onLookup = callback }
        var callCounts: [Int] { [issues, orders.count, lookups.count, refunds.count, operatorCancellationCalls, deleted.count] }
        func payment(orderId: String) async throws -> TossPayment? {
            lookups.append(orderId)
            try await onLookup?()
            if let lookupOverride { return lookupOverride }
            guard settledOrders.contains(orderId) else { return nil }
            return receipt(orderId)
        }
        private func receipt(_ orderId: String) -> TossPayment {
            return TossPayment(paymentKey: "synthetic-payment-fixture", orderId: orderId, mId: "synthetic-merchant",
                currency: "KRW", type: "BILLING", method: "카드", totalAmount: chargedAmounts[orderId] ?? 9900,
                balanceAmount: refunds.contains(orderId) ? 0 : chargedAmounts[orderId] ?? 9900,
                status: refunds.contains(orderId) ? "CANCELED" : "DONE")
        }
        func cancelPayment(paymentKey: String, orderId: String) async throws -> TossPayment {
            if !refunds.contains(orderId) { refunds.append(orderId) }
            return receipt(orderId)
        }
        var operatorCancellationCalls = 0
        func cancelOperatorPayment(paymentKey: String, operationID: UUID, amount: Int, expectedBalance: Int) async throws -> TossPayment {
            operatorCancellationCalls += 1
            guard let current = lookupOverride, current.paymentKey == paymentKey, current.balanceAmount == expectedBalance else {
                throw TossError.unavailable
            }
            let balance = expectedBalance - amount
            lookupOverride = TossPayment(paymentKey: paymentKey, orderId: current.orderId, mId: current.mId,
                currency: current.currency, type: current.type, method: current.method, totalAmount: current.totalAmount,
                balanceAmount: balance, status: balance == 0 ? "CANCELED" : "PARTIAL_CANCELED",
                cancels: [.init(transactionKey: "synthetic-cancel", cancelReason: "sr_cancel_" + operationID.uuidString.lowercased(),
                                cancelAmount: amount, cancelStatus: "DONE")])
            throw TossError.unavailable
        }
        var issues = 0
        var issuanceKeys: [String] = []
        var onIssue: (@Sendable () async throws -> Void)?
        var cardSummary = "CARD"
        func setOnIssue(_ callback: @escaping @Sendable () async throws -> Void) { onIssue = callback }
        func setCardSummary(_ value: String) { cardSummary = value }
        var failingCustomers: Set<String> = []
        var onCharge: (@Sendable () async throws -> Void)?
        func failCustomer(_ customer: String) { failingCustomers.insert(customer) }
        func setOnCharge(_ callback: @escaping @Sendable () async throws -> Void) { onCharge = callback }
        func setIssueFails(_ value: Bool) { issueFails = value }
        func setChargeFails(_ value: Bool) { chargeFails = value }
        func issueBillingKey(authKey: String, customerKey: String, idempotencyKey: String) async throws -> TossBillingKey {
            issues += 1
            issuanceKeys.append(idempotencyKey)
            try await onIssue?()
            if issueFails { throw TossError.unavailable }
            return TossBillingKey(billingKey: "synthetic-billing-fixture", cardSummary: cardSummary, merchantID: "synthetic-merchant")
        }
        func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> TossPayment {
            orders.append(orderId)
            chargedAmounts[orderId] = amount
            try await onCharge?()
            if chargeFails || failingCustomers.contains(customerKey) { throw TossError.unavailable }
            settledOrders.insert(orderId)
            if loseResponse { loseResponse = false; throw TossError.unavailable }
            return receipt(orderId)
        }
    }
    actor Session: SessionManaging {
        let actor: AuthenticatedActor
        init(_ actor: AuthenticatedActor) { self.actor = actor }
        func create(_ record: NewSessionRecord) async throws -> StoredSession { StoredSession(id: UUID(), userID: record.userID, expiresAt: record.expiresAt) }
        func createForLogin(_ record: NewSessionRecord, expectedPasswordHash: String) async throws -> AuthenticatedActor { actor }
        func resolveActor(tokenHash: String, now: Date) async throws -> AuthenticatedActor? { actor }
        func revoke(tokenHash: String) async throws {}
    }
    static func hasher() -> TokenHasher { try! TokenHasher(pepper: "synthetic-billing-pepper") }
    static func session(_ req: inout XCTHTTPRequest) {
        req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "synthetic-session")))
        let token = DashboardCSRF.token(hasher: hasher(), session: "synthetic-session")
        var cookies = req.headers.cookie ?? HTTPCookies()
        cookies[DashboardCSRF.cookieName(production: false)] = .init(string: token)
        req.headers.cookie = cookies
        req.headers.replaceOrAdd(name: DashboardCSRF.header, value: token)
        req.headers.contentType = .json
    }
    // The shared helper guards RUN_DB_INTEGRATION_TESTS before touching its disposable database.
    private func withDB(_ body: (Application, UUID, FakeToss) async throws -> Void) async throws {
        try await ArtifactStorageClaimDBTests.withDB(useTemplate: true) { app, package in
            let scope = try await package.$scope.get(on: app.db)
            let org = scope.$organization.id
            try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).delete()
            let user = User(email: "billing-fixture@example.invalid", name: "Owner")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            try await Membership(userID: userID, organizationID: org, role: .owner).create(on: app.db)
            app.tokenHasher = Self.hasher()
            let actor = AuthenticatedActor(userID: userID, email: user.email, name: user.name, memberships: [])
            app.sessionStoreFactory = { _ in Session(actor) }
            let fake = FakeToss()
            app.tossClient = fake
            app.tossWebhookSecurityKey = "synthetic-security-fixture"
            try app.register(collection: BillingController())
            try await body(app, org, fake)
        }
    }
    private func customer(_ app: Application, org: UUID) async throws -> String {
        try await app.test(.POST, "api/orgs/\(org)/billing/customer-key", beforeRequest: Self.session, afterResponse: { res async in
            XCTAssertEqual(res.status, .ok)
        })
        let row = try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).first()
        return try XCTUnwrap(row).customerKey
    }
    func testOperatorCancellationReconcilesLostFullAndPartialResponsesWithoutResubmitting() async throws {
        try await withDB { app, org, fake in
            let other = try Organization(name: "Other payment owner", slug: "other-payment-owner")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            for (amount, requestOrg) in [(100, org), (900, org), (200, otherID)] {
                let now = Date(), order = "fixture-operator-" + String(amount), operationID = UUID()
                let frozen = BillingReconciliation.Request(organizationID: requestOrg, orderID: order, amount: 900, orderName: "Fixture",
                    customerKey: "fixture", encryptedKey: nil, environment: "test", credentialID: fake.credentialID,
                    merchantID: "synthetic-merchant", start: now, end: now.addingTimeInterval(3600), previousStart: now,
                    previousEnd: now, renewal: false, actorID: nil, confirmationID: nil, invoiceID: nil,
                    usageAuthorizationID: nil, startingCanceled: nil, createdAt: now, replayAllowed: false)
                let attempt = BillingPaymentAttempt()
                attempt.$organization.id = org
                attempt.orderID = order
                attempt.periodStart = frozen.start
                attempt.periodEnd = frozen.end
                attempt.environment = "test"
                attempt.amountWon = 900
                attempt.balanceWon = 900
                attempt.completed = true
                attempt.paymentStatus = "paid"
                attempt.reconciliationPending = false
                attempt.requestJSON = String(decoding: try JSONEncoder().encode(frozen), as: UTF8.self)
                try await attempt.create(on: app.db)
                let operation = OperatorPaymentCancellation()
                operation.id = UUID()
                operation.attemptID = try attempt.requireID()
                operation.actorID = UUID()
                operation.amountWon = amount
                operation.expectedBalanceWon = amount == 100 ? 901 : 900
                operation.credentialID = fake.credentialID
                operation.createdAt = now
                try await operation.create(on: app.db)
                await fake.setLookupOverride(TossPayment(paymentKey: "synthetic-payment", orderId: order, mId: "synthetic-merchant",
                    currency: "KRW", type: "BILLING", method: "카드", totalAmount: 900, balanceAmount: 900, status: "DONE"))
                let callsBefore = await fake.operatorCancellationCalls
                if requestOrg != org {
                    let result = try await OperatorPaymentCancellationService.resolve(operation.requireID(), database: app.db, client: fake) {
                        XCTFail("Mismatched organization reached submission authorization")
                        return false
                    }
                    XCTAssertEqual(result, .pending)
                    let calls = await fake.operatorCancellationCalls
                    XCTAssertEqual(calls, callsBefore)
                    let stored = try await OperatorPaymentCancellation.find(operation.requireID(), on: app.db)
                    XCTAssertNil(try XCTUnwrap(stored).completedAt)
                    continue
                }
                do {
                    let rejectedID = try operation.requireID()
                    let rejected = try await OperatorPaymentCancellationService.resolve(rejectedID, database: app.db, client: fake) { amount == 100 }
                    XCTAssertEqual(rejected, .rejected)
                    let saved = try await OperatorPaymentCancellation.find(rejectedID, on: app.db)
                    XCTAssertEqual(saved?.rejected, true)
                    let calls = await fake.operatorCancellationCalls
                    XCTAssertEqual(calls, callsBefore)
                    let replacement = OperatorPaymentCancellation()
                    replacement.id = operationID
                    replacement.attemptID = operation.attemptID
                    replacement.actorID = operation.actorID
                    replacement.amountWon = amount
                    replacement.expectedBalanceWon = 900
                    replacement.credentialID = fake.credentialID
                    replacement.createdAt = now
                    try await replacement.create(on: app.db)
                }
                let unsubmitted = try await OperatorPaymentCancellationService.resolve(operationID, database: app.db, client: fake)
                XCTAssertEqual(unsubmitted, .pending)
                do {
                    _ = try await OperatorPaymentCancellationService.resolve(operationID, database: app.db, client: fake) { true }
                    XCTFail("Fixture should lose the cancellation response")
                } catch TossError.unavailable {}
                let pending = try await OperatorPaymentCancellation.find(operationID, on: app.db)
                XCTAssertNil(pending?.completedAt)
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                try await sql.raw("ALTER TABLE operator_audit_events ADD CONSTRAINT reject_cancellation_receipt CHECK (action <> 'operator.payment.cancellation-confirmed') NOT VALID").run()
                do {
                    _ = try await OperatorPaymentCancellationService.resolve(operationID, database: app.db, client: fake)
                    XCTFail("Audit rejection should roll back receipt application")
                } catch {}
                let rolledBack = try await OperatorPaymentCancellation.find(operationID, on: app.db)
                let unchanged = try await BillingPaymentAttempt.find(operation.attemptID, on: app.db)
                XCTAssertNil(rolledBack?.completedAt)
                XCTAssertEqual(unchanged?.reconciliationPending, false)
                try await sql.raw("ALTER TABLE operator_audit_events DROP CONSTRAINT reject_cancellation_receipt").run()
                let confirmed = try await OperatorPaymentCancellationService.resolve(operationID, database: app.db, client: fake)
                XCTAssertEqual(confirmed, .providerConfirmed)
                let calls = await fake.operatorCancellationCalls
                XCTAssertEqual(calls, callsBefore + 1)
                let saved = try await OperatorPaymentCancellation.find(operationID, on: app.db)
                XCTAssertNotNil(saved?.completedAt)
                let updated = try await BillingPaymentAttempt.find(operation.attemptID, on: app.db)
                XCTAssertEqual(updated?.reconciliationPending, true)
                let events = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == operationID)
                    .filter(\.$action == "operator.payment.cancellation-confirmed").count()
                XCTAssertEqual(events, 1)
                try await Self.usageReconcile(app, fake: fake, at: now.addingTimeInterval(TimeInterval(amount) * 60))
                let settled = try await BillingPaymentAttempt.find(operation.attemptID, on: app.db)
                XCTAssertEqual(settled?.balanceWon, 900 - amount)
                XCTAssertEqual(settled?.paymentStatus, amount == 900 ? "canceled" : "partial_canceled")
                XCTAssertEqual(settled?.reconciliationPending, false)

            }
        }
    }

    func testCustomerKeyIsStablePerOrganizationAndDifferentAcrossOrganizations() async throws {
        try await withDB { app, org, _ in
            let first = try await self.customer(app, org: org)
            let second = try await self.customer(app, org: org)
            XCTAssertTrue(first == second)
            XCTAssertTrue((22...50).contains(first.count))
            let other = try Organization(name: "Other billing", slug: "other-billing")
            try await other.create(on: app.db)
            let membershipValue = try await Membership.query(on: app.db).filter(\.$organization.$id == org).first()
            let membership = try XCTUnwrap(membershipValue)
            let otherID = try other.requireID()
            try await Membership(userID: membership.$user.id, organizationID: otherID, role: .owner).create(on: app.db)
            let otherKey = try await self.customer(app, org: otherID)
            XCTAssertFalse(first == otherKey)
        }
    }
    func testOtherCustomerKeyRejectedAndIssueFailureLeavesSubscriptionUnchanged() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            let other = try Organization(name: "Other customer", slug: "other-customer")
            try await other.create(on: app.db)
            let otherKey = BillingController.newCustomerKey()
            try await OrganizationSubscription(organizationID: other.requireID(), tier: .free, customerKey: otherKey,
                currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(86_400)).create(on: app.db)
            let path = "api/orgs/\(org)/billing/prepare"
            try await app.test(.POST, path, beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: otherKey))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            await fake.setIssueFails(true)
            let beforeValue = try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).first()
            let before = try XCTUnwrap(beforeValue)
            try await app.test(.POST, path, beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            let afterValue = try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).first()
            let after = try XCTUnwrap(afterValue)
            XCTAssertEqual(before.tier, after.tier)
            XCTAssertEqual(before.status, after.status)
            XCTAssertEqual(before.currentPeriodStart, after.currentPeriodStart)
            XCTAssertEqual(before.currentPeriodEnd, after.currentPeriodEnd)
            XCTAssertNil(after.billingKey)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
        }
    }
    func testChargeRetryUsesDurableOrderAndSnapshotNeverContainsBillingKey() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setChargeFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            let before = await fake.orders
            XCTAssertEqual(before.count, 1)
            await fake.setChargeFails(false)
            if let job = try configuredBillingJobs(app).first(where: { $0.name == "billing-reconcile" }) {
                _ = try await JobScheduler.run(job, on: app.db)
            } else {
                XCTFail("Billing reconciliation job is not registered")
            }
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 2)
            XCTAssertTrue(orders.first == orders.last)
            let issues = await fake.issues
            XCTAssertEqual(issues, 1)
            let payment = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).first()
            XCTAssertEqual(payment?.paymentStatus, "paid")
            let confirmation = try await BillingConfirmation.find(quote.requireID(), on: app.db)
            XCTAssertEqual(confirmation?.state, "completed")
            let subscription = try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).first()
            XCTAssertEqual(subscription?.tier, .pro)
            XCTAssertEqual(subscription?.status, .active)
            try await app.test(.GET, "api/orgs/\(org)/billing", beforeRequest: Self.session, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                let text = res.body.string
                XCTAssertFalse(text.contains("billingKey"))
                XCTAssertFalse(text.contains("billing_key"))
                XCTAssertFalse(text.contains("synthetic-billing-fixture"))
            })
        }
    }
    func testLegacyPaymentOrderCannotMoveToAnotherOrganization() async throws {
        try await withDB { app, org, _ in
            let other = try Organization(name: "Other order owner", slug: "other-order-owner")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = org
            attempt.orderID = "legacy-order-ownership-fixture"
            attempt.periodStart = Date(timeIntervalSince1970: 1_700_000_000)
            attempt.periodEnd = attempt.periodStart.addingTimeInterval(86_400)
            attempt.completed = false
            try await attempt.create(on: app.db)
            XCTAssertNil(attempt.requestJSON)

            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            do {
                try await sql.raw("""
                    UPDATE billing_payment_attempts
                    SET organization_id = \(bind: otherID) WHERE id = \(bind: attempt.requireID())
                    """).run()
                XCTFail("Legacy order moved to another organization")
            } catch let error as PSQLError {
                XCTAssertEqual(error.serverInfo?[.sqlState], "23514")
                XCTAssertEqual(error.serverInfo?[.message], "immutable billing order organization")
            }

            attempt.completed = true
            attempt.paymentStatus = "paid"
            try await attempt.update(on: app.db)
            let stored = try await BillingPaymentAttempt.find(attempt.requireID(), on: app.db)
            XCTAssertEqual(stored?.$organization.id, org)
            XCTAssertEqual(stored?.paymentStatus, "paid")
            XCTAssertEqual(stored?.completed, true)
        }
    }

    func testPaymentsOwnerGetsNewest24RowsWithoutKeysOrOrderIDs() async throws {
        try await withDB { app, org, _ in
            _ = try await self.customer(app, org: org)
            let subscriptionValue = try await OrganizationSubscription.query(on: app.db)
                .filter(\.$organization.$id == org).first()
            let subscription = try XCTUnwrap(subscriptionValue)
            subscription.billingKey = "synthetic-billing-fixture"
            try await subscription.update(on: app.db)
            let other = try Organization(name: "Other payments", slug: "other-payments")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            for index in 0..<26 {
                let attempt = BillingPaymentAttempt()
                attempt.$organization.id = index == 25 ? otherID : org
                attempt.orderID = "synthetic-private-order-\(index)"
                attempt.periodStart = start.addingTimeInterval(Double(index) * 86_400)
                attempt.periodEnd = attempt.periodStart.addingTimeInterval(86_400)
                attempt.completed = index % 2 == 0
                attempt.paymentStatus = attempt.completed ? "paid" : "pending"
                try await attempt.create(on: app.db)
            }
            try await app.test(.GET, "api/orgs/\(org)/billing/payments", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                let rows = try res.content.decode([BillingController.PaymentHistoryEntry].self)
                XCTAssertEqual(rows.count, 24)
                for (index, row) in rows.enumerated() {
                    let expected = 24 - index
                    XCTAssertEqual(row.periodStart, start.addingTimeInterval(Double(expected) * 86_400))
                    XCTAssertEqual(row.periodEnd, row.periodStart.addingTimeInterval(86_400))
                    XCTAssertEqual(row.amountWon, 9900)
                    XCTAssertEqual(row.status, expected % 2 == 0 ? "paid" : "pending")
                }
                let text = res.body.string
                for secret in ["billingKey", "billing_key", "customerKey", "orderId", "orderID", "order_id", "synthetic-private-order", "synthetic-billing-fixture", subscription.customerKey] {
                    XCTAssertFalse(text.contains(secret))
                }
            })
        }
    }

    func testPaymentsMemberGets404() async throws {
        try await withDB { app, org, _ in
            let membershipValue = try await Membership.query(on: app.db)
                .filter(\.$organization.$id == org).filter(\.$role == .owner).first()
            let membership = try XCTUnwrap(membershipValue)
            membership.role = .member
            try await membership.update(on: app.db)
            try await app.test(.GET, "api/orgs/\(org)/billing/payments", beforeRequest: Self.session,
                               afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testPaymentsDisabledGets503() async throws {
        try await withDB { app, org, _ in
            app.tossClient = nil
            try await app.test(.GET, "api/orgs/\(org)/billing/payments", beforeRequest: Self.session,
                               afterResponse: { res async in XCTAssertEqual(res.status, .serviceUnavailable) })
        }
    }

    static func signature(_ data: Data) -> String {
        var message = data
        message.append(contentsOf: ":2026-11-03T00:00:00Z".utf8)
        return "v1:" + Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data("synthetic-security-fixture".utf8)))).base64EncodedString()
    }
    func testWebhookWithoutEventIDUsesTransmissionIDAndRejectsMissingIdentity() async throws {
        try await withDB { app, org, _ in
            let start = Self.date("2026-11-01T00:00:00Z")
            let row = try await self.renewalSubscription(app, org: org, end: Self.date("2026-12-01T00:00:00Z"))
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = org
            attempt.orderID = BillingController.orderID(org: org, start: start)
            attempt.periodStart = start
            attempt.periodEnd = row.currentPeriodEnd
            attempt.completed = true
            attempt.paymentStatus = "paid"
            attempt.balanceWon = 9900
            try await attempt.create(on: app.db)
            let body = try JSONSerialization.data(withJSONObject: ["eventType": "PAYMENT_STATUS_CHANGED", "createdAt": "2026-11-03T01:00:00Z",
                "data": ["orderId": attempt.orderID, "status": "CANCELED", "totalAmount": 9900, "balanceAmount": 0]])
            func send(transmissionID: String? = nil) async throws {
                try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
                    req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
                    req.headers.add(name: "tosspayments-webhook-signature", value: Self.signature(body))
                    if let transmissionID {
                        req.headers.add(name: "tosspayments-webhook-transmission-id", value: transmissionID)
                    }
                    req.body.writeBytes(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, transmissionID == nil ? .badRequest : .ok) })
            }
            try await send()
            let zero = try await BillingWebhookEvent.query(on: app.db).count()
            XCTAssertEqual(zero, 0)
            try await send(transmissionID: "synthetic-transmission")
            let firstCount = try await BillingWebhookEvent.query(on: app.db).count()
            XCTAssertEqual(firstCount, 1)
            try await send(transmissionID: "synthetic-retry-transmission")
            let count = try await BillingWebhookEvent.query(on: app.db).count()
            XCTAssertEqual(count, 1)
            let canceled = try await BillingController.subscription(org, on: app.db)
            let payment = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertEqual(canceled?.tier, .free)
            XCTAssertEqual(payment?.paymentStatus, "canceled")
            XCTAssertEqual(payment?.balanceWon, 0)
        }
    }

    func testWebhookDuplicateIsProcessedOnceAndBadSignatureCannotInsert() async throws {
        try await withDB { app, org, _ in
            _ = try await self.customer(app, org: org)
            let subscriptionValue = try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).first()
            let subscription = try XCTUnwrap(subscriptionValue)
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = org
            attempt.orderID = BillingController.orderID(org: org, start: subscription.currentPeriodStart)
            attempt.periodStart = subscription.currentPeriodStart
            attempt.periodEnd = subscription.currentPeriodEnd
            attempt.completed = false
            try await attempt.create(on: app.db)
            func send(status: String, signatureValid: Bool = true) async throws {
                let body = try JSONSerialization.data(withJSONObject: ["eventId": "synthetic-event", "eventType": "PAYMENT_STATUS_CHANGED", "createdAt": "2026-11-03T00:00:00Z", "data": ["orderId": attempt.orderID, "status": status, "totalAmount": 9900]])
                try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
                    req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
                    req.headers.add(name: "tosspayments-webhook-signature", value: signatureValid ? Self.signature(body) : "v1:invalid")
                    req.body.writeBytes(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, signatureValid ? .ok : .unauthorized) })
            }
            try await send(status: "DONE", signatureValid: false)
            let zero = try await BillingWebhookEvent.query(on: app.db).count()
            XCTAssertEqual(zero, 0)
            try await send(status: "DONE")
            // Same event identity with another valid payload must not apply again.
            try await send(status: "ABORTED")
            let updatedValue = try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).first()
            let updated = try XCTUnwrap(updatedValue)
            XCTAssertEqual(updated.status, .active)
            XCTAssertEqual(updated.tier, .pro)
            let count = try await BillingWebhookEvent.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }
}

extension TossBillingDBTests {
    func testOwnerSessionAndCSRFRequiredAndCancellationRemovesKey() async throws {
        try await withDB { app, org, fake in
            let path = "api/orgs/\(org)/billing"
            try await app.test(.GET, path, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
            try await app.test(.POST, path + "/cancel", beforeRequest: { req in
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "synthetic-session")))
                req.headers.contentType = .json
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            try await app.test(.POST, path + "/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let charged = await fake.orders
            XCTAssertEqual(charged.count, 1)
            try await app.test(.POST, path + "/cancel", beforeRequest: Self.session, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let row = try await OrganizationSubscription.query(on: app.db).filter(\.$organization.$id == org).first()
            let canceled = try XCTUnwrap(row)
            XCTAssertEqual(canceled.status, .canceled)
            XCTAssertNil(canceled.billingKey)
            let membershipValue = try await Membership.query(on: app.db).filter(\.$organization.$id == org).first()
            let membership = try XCTUnwrap(membershipValue)
            membership.role = .member
            try await membership.update(on: app.db)
            try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }
}

extension TossBillingDBTests {
    private static func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }

    private func renewalSubscription(_ app: Application, org: UUID, end: Date,
                                     status: SubscriptionStatus = .active) async throws -> OrganizationSubscription {
        let row = OrganizationSubscription(organizationID: org, tier: .pro, status: status,
            customerKey: BillingController.newCustomerKey(), billingKey: try app.tossClient!.cipher.encrypt("synthetic-renewal-key"),
            currentPeriodStart: BillingController.calendar.date(byAdding: .month, value: -1, to: end)!, currentPeriodEnd: end)
        try await row.create(on: app.db)
        return row
    }

    private func renew(_ app: Application, fake: FakeToss, at: Date) async throws {
        let job = BillingRenewalJob(database: app.db, client: fake, logger: app.logger, now: { at })
        _ = try await JobScheduler.run(job, on: app.db, at: at)
    }

    func testRenewalMonthEndSuccessAndRepeatedTickDoesNotCharge() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: end)
            try await self.renew(app, fake: fake, at: end)
            try await self.renew(app, fake: fake, at: end)
            // A different scheduler tick must also recheck the paid period.
            try await self.renew(app, fake: fake, at: end.addingTimeInterval(60))
            let orders = await fake.orders
            XCTAssertEqual(orders, [BillingController.orderID(org: org, start: end)])
            let value = try await BillingController.subscription(org, on: app.db)
            let row = try XCTUnwrap(value)
            XCTAssertEqual(row.currentPeriodStart, end)
            XCTAssertEqual(row.currentPeriodEnd, Self.date("2027-02-28T12:00:00Z"))
            XCTAssertEqual(row.status, .active)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
            XCTAssertEqual(attempts.count, 1)
            XCTAssertEqual(attempts.first?.completed, true)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "billing.renewal").all()
            XCTAssertEqual(audits.map(\.outcome), [.success])
        }
    }

    func testRenewalFailureDailyLimitAndGraceExpiry() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: end)
            await fake.setChargeFails(true)
            for seconds: TimeInterval in [0, 60, 86_399, 86_400, 86_460, 172_800, 259_200, 345_600] {
                try await self.renew(app, fake: fake, at: end.addingTimeInterval(seconds))
            }
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 3)
            XCTAssertEqual(Set(orders), [BillingController.orderID(org: org, start: end)])
            let value = try await BillingController.subscription(org, on: app.db)
            let row = try XCTUnwrap(value)
            XCTAssertEqual(row.status, .pastDue)
            XCTAssertEqual(row.effectiveTier(now: end.addingTimeInterval(259_199)), .pro)
            XCTAssertEqual(row.effectiveTier(now: end.addingTimeInterval(259_200)), .free)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "billing.renewal").all()
            XCTAssertEqual(audits.map(\.outcome), [.failure, .failure, .failure])
        }
    }

    func testRenewalRetrySucceedsWithSameDurableOrder() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: end)
            await fake.setChargeFails(true)
            try await self.renew(app, fake: fake, at: end)
            await fake.setChargeFails(false)
            try await self.renew(app, fake: fake, at: end.addingTimeInterval(86_400))
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 2)
            XCTAssertEqual(orders.first, orders.last)
            let row = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(row?.status, .active)
            XCTAssertEqual(row?.currentPeriodStart, end)
        }
    }

    func testSuccessfulChargeThenCommitFailureRetainsOrderAndDailyLease() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: end)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE billing_payment_attempts ADD CONSTRAINT reject_completion_test CHECK (completed = false)").run()
            try await self.renew(app, fake: fake, at: end)
            let before = try await BillingPaymentAttempt.query(on: app.db).all()
            XCTAssertEqual(before.count, 1)
            XCTAssertEqual(before.first?.completed, false)
            let old = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(old?.currentPeriodEnd, end)
            try await sql.raw("ALTER TABLE billing_payment_attempts DROP CONSTRAINT reject_completion_test").run()
            try await self.renew(app, fake: fake, at: end.addingTimeInterval(60))
            let once = await fake.orders
            XCTAssertEqual(once.count, 1)
            try await self.renew(app, fake: fake, at: end.addingTimeInterval(86_400))
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
            let lookups = await fake.lookups
            XCTAssertEqual(lookups, [try XCTUnwrap(before.first?.orderID)])
            XCTAssertEqual(orders.first, before.first?.orderID)
            XCTAssertEqual(orders.last, before.first?.orderID)
            let settled = await fake.settledOrders
            XCTAssertEqual(settled.count, 1)
            let after = try await BillingPaymentAttempt.query(on: app.db).all()
            XCTAssertEqual(after.count, 1)
            XCTAssertEqual(after.first?.completed, true)
        }
    }

    func testReconciliationCannotTakeOverWhileAutomaticChargeMayStillSucceed() async throws {
        try await withDB { app, org, fake in
            let at = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: at)
            await fake.setOnCharge {
                let payment = try await BillingPaymentAttempt.query(on: app.db).first()
                let competingTime = at.addingTimeInterval(61)
                guard let leaseUntil = payment?.leaseUntil, leaseUntil > competingTime else {
                    XCTFail("The payment lease expired while the provider could still respond")
                    return
                }
                try await Self.usageReconcile(app, fake: fake, at: competingTime)
                let lookups = await fake.lookups
                XCTAssertTrue(lookups.isEmpty)
                let current = try await BillingPaymentAttempt.find(payment?.id, on: app.db)
                XCTAssertEqual(current?.leaseToken, payment?.leaseToken)
            }
            try await self.renew(app, fake: fake, at: at)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
            let payment = try await BillingPaymentAttempt.query(on: app.db).first()
            XCTAssertEqual(payment?.completed, true)
            XCTAssertNil(payment?.leaseToken)
        }
    }

    func testCancellationDuringRenewalCannotBeOverwritten() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: end)
            await fake.setOnCharge {
                try await app.db.transaction { tx in
                    try await BillingController.lock(org, on: tx)
                    let value = try await BillingController.subscription(org, on: tx)
                    let row = try XCTUnwrap(value)
                    row.status = .canceled
                    row.billingKey = nil
                    try await row.update(on: tx)
                }
            }
            try await self.renew(app, fake: fake, at: end)
            let value = try await BillingController.subscription(org, on: app.db)
            let row = try XCTUnwrap(value)
            XCTAssertEqual(row.status, .canceled)
            XCTAssertNil(row.billingKey)
            XCTAssertEqual(row.currentPeriodEnd, end)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
            XCTAssertEqual(attempts.first?.completed, false)
            try await self.renew(app, fake: fake, at: end.addingTimeInterval(86_400))
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testResubscribeWithinPaidPeriodIssuesNewKeyWithoutCharge() async throws {
        try await withDB { app, org, fake in
            let end = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400)
            let row = try await self.renewalSubscription(app, org: org, end: end, status: .canceled)
            row.billingKey = nil
            try await row.update(on: app.db)
            XCTAssertEqual(row.effectiveTier(), .pro)
            XCTAssertEqual(row.effectiveTier(now: end), .free)
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            XCTAssertEqual(try BillingConfirmations.input(quote).amountWon, 0)
            let before = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(before?.status, .canceled)
            XCTAssertNil(before?.billingKey)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let updated = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(updated?.status, .active)
            XCTAssertEqual(try app.tossClient!.cipher.decrypt(XCTUnwrap(updated?.billingKey)), "synthetic-billing-fixture")
            XCTAssertEqual(updated?.currentPeriodStart, row.currentPeriodStart)
            XCTAssertEqual(updated?.currentPeriodEnd, end)
            let orders = await fake.orders
            let issues = await fake.issues
            XCTAssertEqual(orders.count, 0)
            XCTAssertEqual(issues, 1)
        }
    }

    func testCancellationAndDeletionPreserveAnotherOrganizationsSubscription() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: end)
            let other = try Organization(name: "Unaffected organization", slug: "unaffected-org")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            let otherSubscription = OrganizationSubscription(organizationID: otherID, tier: .pro,
                customerKey: BillingController.newCustomerKey(), billingKey: try fake.cipher.encrypt("synthetic-other-key"),
                currentPeriodStart: Self.date("2026-12-31T12:00:00Z"), currentPeriodEnd: end)
            try await otherSubscription.create(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            func otherSnapshot() async throws -> String {
                let row = try await sql.raw("""
                    SELECT to_jsonb(subscription)::text AS snapshot
                    FROM organization_subscriptions subscription WHERE organization_id = \(bind: otherID)
                    """).first()
                return try XCTUnwrap(row).decode(column: "snapshot", as: String.self)
            }

            let ownerValue = try await Membership.query(on: app.db).filter(\.$organization.$id == org).first()
            let owner = try XCTUnwrap(ownerValue)
            try await Membership(userID: owner.$user.id, organizationID: otherID, role: .owner).create(on: app.db)
            let before = try await otherSnapshot()

            owner.role = .member
            try await owner.update(on: app.db)
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { response async in XCTAssertEqual(response.status, .notFound) })
            try await app.test(.GET, "api/orgs/\(otherID)/billing", beforeRequest: Self.session,
                afterResponse: { response async in XCTAssertEqual(response.status, .ok) })
            let afterRevocation = try await otherSnapshot()
            XCTAssertEqual(afterRevocation, before)
            owner.role = .owner
            try await owner.update(on: app.db)

            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { response async in XCTAssertEqual(response.status, .ok) })
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertNil(canceled?.billingKey)
            let afterCancellation = try await otherSnapshot()
            XCTAssertEqual(afterCancellation, before)

            try await sql.raw("DELETE FROM organizations WHERE id = \(bind: org)").run()
            let removed = try await BillingController.subscription(org, on: app.db)
            XCTAssertNil(removed)
            let afterDeletion = try await otherSnapshot()
            XCTAssertEqual(afterDeletion, before)

            try await self.renew(app, fake: fake, at: end)
            let orders = await fake.orders
            XCTAssertEqual(orders, [BillingController.orderID(org: otherID, start: end)])
            let deleted = await fake.deleted
            XCTAssertEqual(deleted, ["synthetic-renewal-key"])
            let renewed = try await BillingController.subscription(otherID, on: app.db)
            XCTAssertEqual(renewed?.status, .active)
            XCTAssertEqual(renewed?.billingKey, otherSubscription.billingKey)
            XCTAssertEqual(renewed?.currentPeriodEnd, Self.date("2027-02-28T12:00:00Z"))
        }
    }

    func testOneOrganizationFailureDoesNotStopNextOrganization() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            let first = try await self.renewalSubscription(app, org: org, end: end)
            await fake.failCustomer(first.customerKey)
            let other = try Organization(name: "Next renewal", slug: "next-renewal")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            _ = try await self.renewalSubscription(app, org: otherID, end: end.addingTimeInterval(1))
            try await self.renew(app, fake: fake, at: end.addingTimeInterval(2))
            let orders = await fake.orders
            XCTAssertEqual(orders, [BillingController.orderID(org: org, start: end),
                BillingController.orderID(org: otherID, start: end.addingTimeInterval(1))])
            let failed = try await BillingController.subscription(org, on: app.db)
            let succeeded = try await BillingController.subscription(otherID, on: app.db)
            XCTAssertEqual(failed?.status, .pastDue)
            XCTAssertEqual(succeeded?.status, .active)
            XCTAssertGreaterThan(try XCTUnwrap(succeeded).currentPeriodEnd, end)
        }
    }

    func testBillingJobNotRegisteredWithoutConfiguredClient() async throws {
        let app = try await Application.make(.testing)
        do {
            XCTAssertNil(app.tossClient)
            XCTAssertTrue(try configuredBillingJobs(app).isEmpty)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}

extension TossBillingDBTests {
    func testRenewalSelectionTransactionFailureCannotCharge() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            _ = try await self.renewalSubscription(app, org: org, end: end)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE job_runs ADD CONSTRAINT reject_renewal_tick_test CHECK (job <> 'billing-renewal')").run()
            do {
                try await self.renew(app, fake: fake, at: end)
                XCTFail("Selection transaction must commit before charging")
            } catch {}
            let orders = await fake.orders
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertTrue(orders.isEmpty)
            XCTAssertEqual(attempts, 0)
            try await sql.raw("ALTER TABLE job_runs DROP CONSTRAINT reject_renewal_tick_test").run()
        }
    }

    func testRenewalExcludesCanceledMissingKeyFutureAndExpiredGrace() async throws {
        try await withDB { app, org, fake in
            let at = Self.date("2027-01-31T12:00:00Z")
            for index in 0..<4 {
                let target: UUID
                if index == 0 { target = org }
                else {
                    let other = try Organization(name: "Excluded renewal \(index)", slug: "excluded-renewal-\(index)")
                    try await other.create(on: app.db)
                    target = try other.requireID()
                }
                let end = index == 2 ? at.addingTimeInterval(1) : index == 3 ? at.addingTimeInterval(-259_200) : at
                let row = try await self.renewalSubscription(app, org: target, end: end,
                    status: index == 0 ? .canceled : index == 3 ? .pastDue : .active)
                if index == 1 { row.billingKey = nil; try await row.update(on: app.db) }
            }
            try await self.renew(app, fake: fake, at: at)
            let orders = await fake.orders
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertTrue(orders.isEmpty)
            XCTAssertEqual(attempts, 0)
        }
    }
}

extension TossBillingDBTests {
    func testLongLapsedActiveSubscriptionNeverBackBillsAcrossTicks() async throws {
        try await withDB { app, org, fake in
            let at = Self.date("2027-03-15T12:00:00Z")
            let end = at.addingTimeInterval(-40 * 86_400)
            let original = try await self.renewalSubscription(app, org: org, end: end)
            for days in [0, 1, 2, 5] {
                let tick = at.addingTimeInterval(TimeInterval(days * 86_400))
                XCTAssertFalse(BillingCharge.eligible(original, at: tick))
                try await self.renew(app, fake: fake, at: tick)
            }
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
            let value = try await BillingController.subscription(org, on: app.db)
            let row = try XCTUnwrap(value)
            XCTAssertEqual(row.status, .active)
            XCTAssertEqual(row.currentPeriodStart, original.currentPeriodStart)
            XCTAssertEqual(row.currentPeriodEnd, end)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
        }
    }

    func testFreeTierWithBillingKeyNeverRenewsWithinWindow() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            let row = try await self.renewalSubscription(app, org: org, end: end)
            row.tier = .free
            for (index, status) in [SubscriptionStatus.active, .pastDue].enumerated() {
                row.status = status
                try await row.update(on: app.db)
                let at = end.addingTimeInterval(TimeInterval(index * 60))
                XCTAssertFalse(BillingCharge.eligible(row, at: at))
                try await self.renew(app, fake: fake, at: at)
                let updated = try await BillingController.subscription(org, on: app.db)
                XCTAssertEqual(updated?.tier, .free)
                XCTAssertEqual(updated?.status, status)
                XCTAssertEqual(updated?.currentPeriodEnd, end)
            }
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
        }
    }

    func testAuthorizeDoesNotReuseExpiredIncompleteAttempt() async throws {
        try await withDB { app, org, fake in
            let at = Self.date("2027-03-15T12:00:00Z")
            let end = at.addingTimeInterval(-40 * 86_400)
            _ = try await self.renewalSubscription(app, org: org, end: end, status: .pastDue)
            let stale = BillingPaymentAttempt()
            stale.$organization.id = org
            stale.periodStart = end
            stale.periodEnd = BillingController.calendar.date(byAdding: .month, value: 1, to: end)!
            stale.orderID = BillingController.orderID(org: org, start: end)
            stale.completed = false
            try await stale.create(on: app.db)
            let result = try await BillingCharge.perform(org: org, database: app.db, client: fake, at: at,
                renewal: false, audit: { _, _ in })
            XCTAssertEqual(result, true)
            let orders = await fake.orders
            XCTAssertEqual(orders, [BillingController.orderID(org: org, start: at)])
            XCTAssertNotEqual(orders.first, stale.orderID)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
            XCTAssertEqual(attempts.count, 2)
            let unchanged = try XCTUnwrap(attempts.first { $0.orderID == stale.orderID })
            XCTAssertFalse(unchanged.completed)
            XCTAssertEqual(unchanged.periodStart, stale.periodStart)
            XCTAssertEqual(unchanged.periodEnd, stale.periodEnd)
            let fresh = try XCTUnwrap(attempts.first { $0.orderID == orders.first })
            XCTAssertEqual(fresh.periodStart, at)
            XCTAssertEqual(fresh.periodEnd, BillingController.calendar.date(byAdding: .month, value: 1, to: at))
            XCTAssertTrue(fresh.completed)
        }
    }
}

extension TossBillingDBTests {
    func testPlaintextMigrationEncryptsOnceAndMissingKeyFails() async throws {
        try await withDB { app, org, fake in
            let end = Self.date("2027-01-31T12:00:00Z")
            let row = try await self.renewalSubscription(app, org: org, end: end)
            row.billingKey = "synthetic-legacy-key"
            try await row.update(on: app.db)
            let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
            do {
                try await EncryptBillingKeys(keyPath: missing).prepare(on: app.db)
                XCTFail("Plaintext migration must fail without a key")
            } catch {}
            let legacy = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(legacy?.billingKey, "synthetic-legacy-key")
            try await EncryptBillingKeys(cipher: fake.cipher).prepare(on: app.db)
            let first = try await BillingController.subscription(org, on: app.db)
            let encrypted = try XCTUnwrap(first?.billingKey)
            XCTAssertTrue(encrypted.hasPrefix("v1:"))
            XCTAssertEqual(try fake.cipher.decrypt(encrypted), "synthetic-legacy-key")
            try await EncryptBillingKeys(cipher: fake.cipher).prepare(on: app.db)
            let second = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(second?.billingKey, encrypted)
        }
    }

    func testEnvironmentMismatchAndCorruptCiphertextNeverCharge() async throws {
        try await withDB { app, org, fake in
            let at = Self.date("2027-01-31T12:00:00Z")
            let row = try await self.renewalSubscription(app, org: org, end: at)
            row.environment = "live"
            try await row.update(on: app.db)
            try await self.renew(app, fake: fake, at: at)
            let excluded = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertEqual(excluded, 0)
            row.environment = "test"
            row.billingKey = "v1:invalid:AAAA"
            try await row.update(on: app.db)
            try await self.renew(app, fake: fake, at: at.addingTimeInterval(60))
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "billing.renewal").all()
            XCTAssertEqual(audits.map(\.outcome), [.failure])
        }
    }

    func testCancelDeletesProviderKeyAfterCommitAndFailureKeepsCancellation() async throws {
        try await withDB { app, org, fake in
            let end = Date().addingTimeInterval(86_400)
            _ = try await self.renewalSubscription(app, org: org, end: end)
            await fake.setOnDelete {
                let committed = try await BillingController.subscription(org, on: app.db)
                XCTAssertEqual(committed?.status, .canceled)
                XCTAssertNil(committed?.billingKey)
            }
            await fake.setDeleteFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let row = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(row?.status, .canceled)
            XCTAssertNil(row?.billingKey)
            let deleted = await fake.deleted
            XCTAssertEqual(deleted, ["synthetic-renewal-key"])
            try await self.renew(app, fake: fake, at: end)
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testWebhookPartialFullCancellationDuplicateReverseAndMismatches() async throws {
        try await withDB { app, org, _ in
            let start = Self.date("2026-11-01T00:00:00Z")
            let row = try await self.renewalSubscription(app, org: org, end: Self.date("2026-12-01T00:00:00Z"))
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = org
            attempt.orderID = BillingController.orderID(org: org, start: start)
            attempt.periodStart = start
            attempt.periodEnd = row.currentPeriodEnd
            attempt.completed = true
            attempt.paymentStatus = "paid"
            attempt.balanceWon = 9900
            try await attempt.create(on: app.db)
            func send(_ id: String, _ status: String, _ time: String, amount: Int = 9900, balance: Int = 0, order: String? = nil) async throws {
                let body = try JSONSerialization.data(withJSONObject: ["eventId": id, "eventType": "PAYMENT_STATUS_CHANGED", "createdAt": time,
                    "data": ["orderId": order ?? attempt.orderID, "status": status, "totalAmount": amount, "balanceAmount": balance]])
                try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
                    req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
                    req.headers.add(name: "tosspayments-webhook-signature", value: Self.signature(body))
                    req.body.writeBytes(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            }
            try await send("bad-amount", "CANCELED", "2026-11-03T01:00:00Z", amount: 1)
            try await send("bad-order", "CANCELED", "2026-11-03T01:00:00Z", order: "unknown")
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.status, .active)
            try await send("partial", "PARTIAL_CANCELED", "2026-11-03T02:00:00Z", balance: 5000)
            try await send("partial", "CANCELED", "2026-11-03T04:00:00Z")
            try await send("old", "CANCELED", "2026-11-03T01:00:00Z")
            let partial = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
            XCTAssertEqual(partial?.paymentStatus, "partial_canceled")
            XCTAssertEqual(partial?.balanceWon, 5000)
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertEqual(canceled?.tier, .pro)
            try await send("full", "CANCELED", "2026-11-03T03:00:00Z")
            try await send("late-done", "DONE", "2026-11-03T04:00:00Z", balance: 9900)
            let full = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
            let free = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(full?.paymentStatus, "canceled")
            XCTAssertEqual(full?.balanceWon, 0)
            XCTAssertEqual(free?.status, .canceled)
            XCTAssertEqual(free?.tier, .free)
        }
    }
}


extension TossBillingDBTests {
    func testRegistrationReturnsServerConfirmationWithoutChargingOrActivatingPro() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setCardSummary("CARD •••• 1234")
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertNotNil(value["confirmationID"] as? String)
                XCTAssertEqual((value["organizationID"] as? String)?.lowercased(), org.uuidString.lowercased())
                XCTAssertEqual(value["amountWon"] as? Int, 9900)
                XCTAssertEqual(value["tier"] as? String, "pro")
                XCTAssertEqual(value["paymentMethod"] as? String, "CARD •••• 1234")
                XCTAssertNotNil(value["organizationName"] as? String)
                XCTAssertNotNil(value["currentPeriodStart"] as? String)
                XCTAssertNotNil(value["currentPeriodEnd"] as? String)
                XCTAssertNotNil(value["expiresAt"] as? String)
                XCTAssertFalse(res.body.string.contains("synthetic-billing-fixture"))
                XCTAssertFalse(res.body.string.contains("synthetic-auth"))
            })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty, "Registration must never start a payment before explicit confirmation")
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.tier, .free)
            XCTAssertNil(subscription?.billingKey)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
        }
    }

    func testBillingKeyIssuanceRunsAfterOrganizationTransactionCommits() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setCardSummary("CARD •••• 1234")
            await fake.setOnIssue {
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    let row = try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext(\(bind: "billing:" + org.uuidString))) AS acquired").first()
                    let acquired = try XCTUnwrap(row).decode(column: "acquired", as: Bool.self)
                    XCTAssertTrue(acquired, "Provider I/O must not hold the billing transaction lock")
                }
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let issues = await fake.issues
            XCTAssertEqual(issues, 1)
        }
    }
}


extension TossBillingDBTests {
    func testReadyConfirmationRejectsChangedSubscriptionWithoutIssuingAnotherKey() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setCardSummary("CARD •••• 1234")
            let path = "api/orgs/\(org)/billing/prepare"
            func send(_ expected: HTTPStatus) async throws {
                try await app.test(.POST, path, beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
                }, afterResponse: { res async in XCTAssertEqual(res.status, expected) })
            }
            try await send(.ok)
            let value = try await BillingController.subscription(org, on: app.db)
            let subscription = try XCTUnwrap(value)
            subscription.status = .pastDue
            try await subscription.update(on: app.db)
            try await send(.conflict)
            let issues = await fake.issues
            let orders = await fake.orders
            XCTAssertEqual(issues, 1)
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testMissingMaskedCardCleansIssuedKeyAndCannotCreatePayableConfirmation() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let row = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).first()
            XCTAssertEqual(row?.state, "closed")
            XCTAssertNil(row?.authKey)
            XCTAssertNil(row?.billingKey)
            let deleted = await fake.deleted
            let orders = await fake.orders
            XCTAssertEqual(deleted, ["synthetic-billing-fixture"])
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testOwnerRevocationDuringRegistrationCannotChargeOrInstallIssuedKey() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setCardSummary("CARD •••• 1234")
            await fake.setOnIssue {
                let value = try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$role == .owner).first()
                let membership = try XCTUnwrap(value)
                membership.role = .member
                try await membership.update(on: app.db)
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let row = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).first()
            XCTAssertEqual(row?.state, "closed")
            XCTAssertNil(row?.authKey)
            XCTAssertNil(row?.billingKey)
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.tier, .free)
            XCTAssertNil(subscription?.billingKey)
            let deleted = await fake.deleted
            let orders = await fake.orders
            XCTAssertEqual(deleted, ["synthetic-billing-fixture"])
            XCTAssertTrue(orders.isEmpty)
        }
    }
}


extension TossBillingDBTests {
    private struct ConfirmationRequest: Content { let confirmationID: UUID }
    private actor ConfirmationCapture {
        var id: UUID?
        func store(_ value: UUID) { id = value }
        func value() -> UUID? { id }
    }

    private func preparedConfirmation(_ app: Application, org: UUID, fake: FakeToss, authKey: String = "synthetic-confirmation-auth") async throws -> BillingConfirmation {
        let key = try await customer(app, org: org)
        let capture = ConfirmationCapture()
        await fake.setCardSummary("CARD •••• 1234")
        try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
            Self.session(&req)
            try req.content.encode(BillingController.Authorization(authKey: authKey, customerKey: key))
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            let response = try res.content.decode(ConfirmationRequest.self)
            await capture.store(response.confirmationID)
        })
        let value = await capture.value()
        let id = try XCTUnwrap(value)
        let row = try await BillingConfirmation.find(id, on: app.db)
        return try XCTUnwrap(row)
    }

    func testConfirmationCannotBeSubmittedToAnotherOwnedOrganization() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let other = try Organization(name: "Other confirmation", slug: "other-confirmation")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            try await Membership(userID: try XCTUnwrap(quote.actorID), organizationID: otherID, role: .owner).create(on: app.db)
            try await app.test(.POST, "api/orgs/\(otherID)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            let beforeOrders = await fake.orders
            XCTAssertTrue(beforeOrders.isEmpty)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
            let own = try await BillingController.subscription(org, on: app.db)
            let untouched = try await BillingController.subscription(otherID, on: app.db)
            XCTAssertEqual(own?.tier, .pro)
            XCTAssertNil(untouched)
        }
    }

    func testRepeatedConfirmationUsesOneFrozenOrderAndPeriod() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            for _ in 0..<2 {
                try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            }
            let orders = await fake.orders
            XCTAssertEqual(orders, ["sr_" + (try quote.requireID()).uuidString.lowercased().replacingOccurrences(of: "-", with: "")])
            let attempts = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).all()
            XCTAssertEqual(attempts.count, 1)
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.currentPeriodStart, attempts.first?.periodStart)
            XCTAssertEqual(subscription?.currentPeriodEnd, attempts.first?.periodEnd)
            XCTAssertEqual(attempts.first?.paymentStatus, "paid")
        }
    }

    func testExpiredConfirmationAndCurrentAdminCannotCharge() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            quote.expiresAt = Date().addingTimeInterval(-1)
            try await quote.update(on: app.db)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let value = try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$user.$id == (try XCTUnwrap(quote.actorID))).first()
            let member = try XCTUnwrap(value)
            member.role = .admin
            try await member.update(on: app.db)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
        }
    }
}


extension TossBillingDBTests {
    func testInFlightPaymentBlocksAnotherRegistrationForTheSameOrganization() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let input = try BillingConfirmations.input(quote)
            await fake.setOnCharge {
                try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(BillingController.Authorization(authKey: "synthetic-other-auth", customerKey: input.customerKey))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let issues = await fake.issues
            let orders = await fake.orders
            XCTAssertEqual(issues, 1)
            XCTAssertEqual(orders.count, 1)
            let quotes = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).count()
            XCTAssertEqual(quotes, 1)
        }
    }
}


extension TossBillingDBTests {
    func testConfirmationStatusReadsCannotCreateAnotherCharge() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let path = "api/orgs/\(org)/billing/confirmations/\(try quote.requireID())"
            try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertEqual(value["purpose"] as? String, "start")
                XCTAssertEqual(value["amountWon"] as? Int, 9900)
            })
            let before = await fake.orders
            XCTAssertTrue(before.isEmpty)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            for _ in 0..<2 {
                try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                })
            }
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }
}


extension TossBillingDBTests {
    func testLegacyAuthorizationEndpointFailsClosedWithoutIssuingOrCharging() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setCardSummary("CARD •••• 1234")
            try await app.test(.POST, "api/orgs/\(org)/billing/authorize", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-legacy-auth", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let issues = await fake.issues
            let orders = await fake.orders
            XCTAssertEqual(issues, 0)
            XCTAssertTrue(orders.isEmpty)
            let rows = try await BillingConfirmation.query(on: app.db).count()
            XCTAssertEqual(rows, 0)
        }
    }

    func testLegacyHostNeverChargesAndTheNewHostPreparesAgain() async throws {
        try await withDB { app, org, fake in
            let origins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
                legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: Date().addingTimeInterval(300))
            app.middleware.use(LegacyDashboardMiddleware(origins: origins), at: .beginning)
            RegistryRouting.installProblemRenderer(app)
            let old = try await self.preparedConfirmation(app, org: org, fake: fake).requireID().uuidString
            let key = try await self.customer(app, org: org), path = "api/orgs/\(org)/billing"
            func send(_ host: String, _ method: HTTPMethod, _ suffix: String, _ body: [String: String] = [:], expect status: HTTPStatus) async throws -> Data {
                let response = try await app.sendRequest(method, path + suffix, beforeRequest: { req async throws in
                    Self.session(&req)
                    req.headers.replaceOrAdd(name: .host, value: host)
                    if method == .POST { try req.content.encode(body, as: .json) }
                })
                XCTAssertEqual(response.status, status, "\(host) \(method) \(suffix)")
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                XCTAssertTrue(response.headers[.setCookie].isEmpty)
                return Data(response.body.readableBytesView)
            }
            func assertLegacyChangesNothing(confirmation: String) async throws {
                let before = try await Self.billingRecords(app, org: org), calls = await fake.callCounts
                let audits = try await AuditEvent.query(on: app.db).count()
                XCTAssertGreaterThan(audits, 0)
                let authorization = ["authKey": "synthetic-legacy-auth", "customerKey": key]
                // The authorize POST passes the host boundary and must fail closed in the real handler.
                for (method, suffix, body) in [(HTTPMethod.GET, "", [:]), (.GET, "/confirmations/" + confirmation, [:]), (.POST, "/authorize", authorization),
                                               (.POST, "/prepare", authorization), (.POST, "/confirm", ["confirmationID": confirmation])] {
                    _ = try await send("app.fixture.invalid", method, suffix, body, expect: .conflict)
                }
                let after = try await Self.billingRecords(app, org: org), callsAfter = await fake.callCounts
                let auditsAfter = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(after, before); XCTAssertEqual(callsAfter, calls); XCTAssertEqual(auditsAfter, audits)
            }
            try await assertLegacyChangesNothing(confirmation: old)
            let prepared = try await send("console.fixture.invalid", .POST, "/prepare",
                ["authKey": "synthetic-console-auth", "customerKey": key], expect: .ok)
            let fresh = try JSONDecoder().decode(ConfirmationRequest.self, from: prepared).confirmationID.uuidString
            XCTAssertNotEqual(fresh, old)
            let unpaid = await fake.orders
            XCTAssertTrue(unpaid.isEmpty)
            _ = try await send("console.fixture.invalid", .POST, "/confirm", ["confirmationID": fresh], expect: .ok)
            // A client whose resolver still returns the legacy edge cannot repeat the settled payment.
            try await assertLegacyChangesNothing(confirmation: fresh)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testPreparationEndpointReturnsConfirmationWithoutAutomaticCharge() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setCardSummary("CARD •••• 1234")
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-prepare-auth", customerKey: key))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertNotNil(value["confirmationID"] as? String)
            })
            let issues = await fake.issues
            let orders = await fake.orders
            XCTAssertEqual(issues, 1)
            XCTAssertTrue(orders.isEmpty)
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.tier, .free)
            XCTAssertNil(subscription?.billingKey)
        }
    }
}


extension TossBillingDBTests {
    private static func runCleanup(_ app: Application, at: Date) async throws {
        guard var job = try configuredBillingJobs(app).first(where: { $0.name == "billing-cleanup" }) as? BillingCleanupJob else {
            XCTFail("Billing cleanup job is not registered")
            return
        }
        job.now = { at }
        _ = try await JobScheduler.run(job, on: app.db, at: at)
    }

    func testCleanupExpiredReadyKeyCommitsIntentBeforeProviderDeletion() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            quote.expiresAt = Date().addingTimeInterval(-1)
            try await quote.update(on: app.db)
            await fake.setOnDelete {
                let stored = try await BillingConfirmation.find(quote.id, on: app.db)
                XCTAssertEqual(stored?.state, "cleanup")
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    let row = try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext(\(bind: "billing:" + org.uuidString))) AS billing, pg_try_advisory_xact_lock(hashtext('job:billing-cleanup')) AS scheduler").first()
                    XCTAssertEqual(try row?.decode(column: "billing", as: Bool.self), true)
                    XCTAssertEqual(try row?.decode(column: "scheduler", as: Bool.self), true)
                }
            }
            let at = Date()
            try await Self.runCleanup(app, at: at)
            try await Self.runCleanup(app, at: at.addingTimeInterval(61))
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(stored?.state, "closed")
            XCTAssertNil(stored?.billingKey)
            XCTAssertNil(stored?.authKey)
            let deleted = await fake.deleted
            let orders = await fake.orders
            XCTAssertEqual(deleted, ["synthetic-billing-fixture"])
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testCleanupRetriesFailedDeletionWithoutChangingSubscription() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setDeleteFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-cleanup-auth", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let value = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).first()
            let quote = try XCTUnwrap(value)
            XCTAssertEqual(quote.state, "cleanup")
            XCTAssertNotNil(quote.billingKey)
            let at = Date().addingTimeInterval(61)
            try await Self.runCleanup(app, at: at)
            let pending = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(pending?.state, "cleanup")
            XCTAssertNotNil(pending?.billingKey)
            await fake.setDeleteFails(false)
            try await Self.runCleanup(app, at: at.addingTimeInterval(61))
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(stored?.state, "closed")
            XCTAssertNil(stored?.billingKey)
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.tier, .free)
            XCTAssertNil(subscription?.billingKey)
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testCleanupRecoversUnknownIssuanceUsingTheSameIdempotencyKeyWithoutCharging() async throws {
        try await withDB { app, org, fake in
            let key = try await self.customer(app, org: org)
            await fake.setIssueFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-unknown-issue", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            let value = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).first()
            let quote = try XCTUnwrap(value)
            XCTAssertEqual(quote.state, "issuing")
            XCTAssertNotNil(quote.authKey)
            quote.expiresAt = Date().addingTimeInterval(-1)
            try await quote.update(on: app.db)
            await fake.setIssueFails(false)
            try await Self.runCleanup(app, at: Date())
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(stored?.state, "closed")
            XCTAssertNil(stored?.billingKey)
            XCTAssertNil(stored?.authKey)
            let keys = await fake.issuanceKeys
            let deleted = await fake.deleted
            let orders = await fake.orders
            XCTAssertEqual(keys.count, 2)
            XCTAssertEqual(Set(keys).count, 1)
            XCTAssertEqual(deleted.count, 1)
            XCTAssertTrue(orders.isEmpty)
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertNil(subscription?.billingKey)
        }
    }

    func testCleanupDoesNotUseRotatedCredentialsForAnExistingIntent() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            quote.expiresAt = Date().addingTimeInterval(-1)
            try await quote.update(on: app.db)
            let rotated = FakeToss(credentialID: "synthetic-credential-v2")
            app.tossClient = rotated
            try await Self.runCleanup(app, at: Date())
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertNotEqual(stored?.state, "closed")
            XCTAssertNotNil(stored?.billingKey)
            let issued = await rotated.issues
            let deleted = await rotated.deleted
            let orders = await rotated.orders
            XCTAssertEqual(issued, 0)
            XCTAssertTrue(deleted.isEmpty)
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testCleanupCannotDeleteAKeyWhileItsPaymentIsInFlight() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setOnCharge {
                let value = try await BillingConfirmation.find(quote.id, on: app.db)
                let current = try XCTUnwrap(value)
                XCTAssertEqual(current.state, "processing")
                current.expiresAt = Date().addingTimeInterval(-1)
                try await current.update(on: app.db)
                try await Self.runCleanup(app, at: Date())
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let deleted = await fake.deleted
            let orders = await fake.orders
            XCTAssertTrue(deleted.isEmpty)
            XCTAssertEqual(orders.count, 1)
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(stored?.state, "completed")
            XCTAssertNotNil(subscription?.billingKey)
        }
    }
}


extension TossBillingDBTests {
    func testCleanupPreservesAKeyInstalledFromAnotherConfirmation() async throws {
        try await withDB { app, org, fake in
            let active = try await self.preparedConfirmation(app, org: org, fake: fake)
            let expired = try await self.preparedConfirmation(app, org: org, fake: fake, authKey: "synthetic-alias-auth")
            XCTAssertNotEqual(active.id, expired.id)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: active.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            expired.expiresAt = Date().addingTimeInterval(-1)
            try await expired.update(on: app.db)
            try await Self.runCleanup(app, at: Date())
            let deleted = await fake.deleted
            XCTAssertTrue(deleted.isEmpty, "A cleanup alias must not delete the subscription's installed provider key")
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertNotNil(subscription?.billingKey)
            let stored = try await BillingConfirmation.find(expired.id, on: app.db)
            XCTAssertEqual(stored?.state, "closed")
            XCTAssertNil(stored?.billingKey)
        }
    }

    func testCleanupTransfersSharedKeyOwnershipToAnUnexpiredConfirmation() async throws {
        try await withDB { app, org, fake in
            let live = try await self.preparedConfirmation(app, org: org, fake: fake)
            let expired = try await self.preparedConfirmation(app, org: org, fake: fake, authKey: "synthetic-ready-alias")
            XCTAssertNotEqual(live.id, expired.id)
            expired.expiresAt = Date().addingTimeInterval(-1)
            try await expired.update(on: app.db)
            try await Self.runCleanup(app, at: Date())
            let deleted = await fake.deleted
            XCTAssertTrue(deleted.isEmpty)
            let stored = try await BillingConfirmation.find(expired.id, on: app.db)
            XCTAssertEqual(stored?.state, "closed")
            XCTAssertNil(stored?.billingKey)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: live.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testCleanupWaitsForAnUnresolvedLiveIssuanceBeforeDeletingAnAlias() async throws {
        try await withDB { app, org, fake in
            let expired = try await self.preparedConfirmation(app, org: org, fake: fake)
            let input = try BillingConfirmations.input(expired)
            await fake.setIssueFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-live-issuance", customerKey: input.customerKey))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            expired.expiresAt = Date().addingTimeInterval(-1)
            try await expired.update(on: app.db)
            try await Self.runCleanup(app, at: Date())
            let deleted = await fake.deleted
            XCTAssertTrue(deleted.isEmpty)
            let stored = try await BillingConfirmation.find(expired.id, on: app.db)
            XCTAssertEqual(stored?.state, "cleanup")
            XCTAssertNotNil(stored?.billingKey)
        }
    }
}


extension TossBillingDBTests {
    private static func reconcile(_ app: Application) async throws {
        guard let job = try configuredBillingJobs(app).first(where: { $0.name == "billing-reconcile" }) else {
            XCTFail("Billing reconciliation job is not registered")
            return
        }
        _ = try await JobScheduler.run(job, on: app.db)
    }

    func testReconcileResponseLossReadsPaidOrderWithoutChargingAgain() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setLoseResponse(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            try await Self.reconcile(app)
            let orders = await fake.orders
            let lookups = await fake.lookups
            XCTAssertEqual(orders.count, 1)
            XCTAssertEqual(lookups, orders)
            let payment = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).first()
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(payment?.paymentStatus, "paid")
            XCTAssertEqual(stored?.state, "completed")
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.tier, .pro)
        }
    }

    func testReconcileProviderSuccessAfterCompletionTransactionRollsBack() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE billing_payment_attempts ADD CONSTRAINT reject_reconcile_completion CHECK (completed = false)").run()
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .internalServerError) })
            try await sql.raw("ALTER TABLE billing_payment_attempts DROP CONSTRAINT reject_reconcile_completion").run()
            try await Self.reconcile(app)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
            let payment = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).first()
            XCTAssertEqual(payment?.completed, true)
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(stored?.state, "completed")
        }
    }

    func testReconcilePaidCancellationKeepsCancellationAndPaidPeriod() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let original = try await BillingController.subscription(org, on: app.db)
            let originalEnd = try XCTUnwrap(original?.currentPeriodEnd)
            await fake.setOnCharge {
                try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                    afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .accepted) })
            try await Self.reconcile(app)
            let subscription = try await BillingController.subscription(org, on: app.db)
            let payment = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).first()
            XCTAssertEqual(payment?.paymentStatus, "canceled")
            XCTAssertEqual(subscription?.status, .canceled)
            XCTAssertNil(subscription?.billingKey)
            XCTAssertEqual(subscription?.currentPeriodEnd, originalEnd)
            let refunds = await fake.refunds
            XCTAssertEqual(refunds.count, 1)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testReconcileDoesNotReplayAnUnpaidRequestAfterOwnerRevocation() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setChargeFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            let value = try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$user.$id == (try XCTUnwrap(quote.actorID))).first()
            let membership = try XCTUnwrap(value)
            membership.role = .member
            try await membership.update(on: app.db)
            await fake.setChargeFails(false)
            try await Self.reconcile(app)
            let orders = await fake.orders
            let lookups = await fake.lookups
            XCTAssertEqual(orders.count, 1)
            XCTAssertEqual(lookups.count, 1)
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.tier, .free)
        }
    }

    func testReconcileRejectsAnotherMerchantReceiptWithoutGrantingPro() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setLoseResponse(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            let order = "sr_" + (try quote.requireID()).uuidString.lowercased().replacingOccurrences(of: "-", with: "")
            await fake.setLookupOverride(TossPayment(paymentKey: "synthetic-foreign-payment", orderId: order,
                mId: "another-merchant", currency: "KRW", type: "BILLING", method: "카드", totalAmount: 9900, balanceAmount: 9900, status: "DONE"))
            try await Self.reconcile(app)
            let subscription = try await BillingController.subscription(org, on: app.db)
            let stored = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(subscription?.tier, .free)
            XCTAssertEqual(stored?.state, "processing")
            let lookups = await fake.lookups
            XCTAssertEqual(lookups.count, 1)
        }
    }
}


extension TossBillingDBTests {
    func testCompletedWebhookStillReconcilesAnInterruptedConfirmation() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setLoseResponse(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            let attempts = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).all()
            let attempt = try XCTUnwrap(attempts.first)
            let body = try JSONSerialization.data(withJSONObject: ["eventId": "synthetic-confirmation-done", "eventType": "PAYMENT_STATUS_CHANGED",
                "createdAt": "2026-11-13T00:00:00Z", "data": ["orderId": attempt.orderID, "status": "DONE", "totalAmount": attempt.amountWon]])
            try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
                req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
                req.headers.add(name: "tosspayments-webhook-signature", value: Self.signature(body))
                req.body.writeBytes(body)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let pending = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
            XCTAssertEqual(pending?.completed, true)
            XCTAssertEqual(pending?.reconciliationPending, true)
            let interrupted = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(interrupted?.state, "processing")
            try await Self.reconcile(app)
            let completed = try await BillingConfirmation.find(quote.id, on: app.db)
            let reconciled = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
            XCTAssertEqual(completed?.state, "completed")
            XCTAssertEqual(reconciled?.reconciliationPending, false)
            let orders = await fake.orders
            let lookups = await fake.lookups
            XCTAssertEqual(orders.count, 1)
            XCTAssertEqual(lookups, orders)
        }
    }

    func testPaymentHistoryUsesThePersistedOrderAmount() async throws {
        try await withDB { app, org, _ in
            _ = try await self.customer(app, org: org)
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = org; attempt.orderID = "synthetic-variable-amount"
            attempt.periodStart = Date(); attempt.periodEnd = Date().addingTimeInterval(86_400)
            attempt.amountWon = 10_100; attempt.completed = true; attempt.paymentStatus = "paid"
            try await attempt.create(on: app.db)
            let body = try JSONSerialization.data(withJSONObject: ["eventId": "synthetic-variable-amount-paid", "eventType": "PAYMENT_STATUS_CHANGED",
                "createdAt": "2026-11-13T00:00:00Z", "data": ["orderId": attempt.orderID, "status": "DONE", "totalAmount": 10_100]])
            try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
                req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
                req.headers.add(name: "tosspayments-webhook-signature", value: Self.signature(body))
                req.body.writeBytes(body)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let paid = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
            XCTAssertEqual(paid?.balanceWon, 10_100)
            XCTAssertEqual(paid?.reconciliationPending, true)
            try await app.test(.GET, "api/orgs/\(org)/billing/payments", beforeRequest: Self.session,
                afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let rows = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [[String: Any]]
                    XCTAssertEqual(rows?.first?["amountWon"] as? Int, 10_100)
                })
        }
    }
}


extension TossBillingDBTests {
    private struct UsageInvoiceRow: Decodable {
        let environment: String
        let revision: Int
        let transfer_bytes: Int64
        let amount_won: Int
        let collected_won: Int
    }

    private func invoiceJob(_ app: Application) throws -> (any ScheduledJob)? {
        let job = try configuredBillingJobs(app).first { $0.name == "billing-usage-invoices" }
        if job == nil { XCTFail("Monthly usage invoice job is not registered") }
        return job
    }

    private func usageArtifact(_ app: Application) async throws -> UUID {
        let packages = try await RegistryCore.Package.query(on: app.db).all()
        let package = try XCTUnwrap(packages.first)
        let release = Release(packageID: try package.requireID(), version: try SemanticVersion("9.9.9"))
        try await release.create(on: app.db)
        let artifact = try Artifact(releaseID: release.requireID(), kind: .sourceArchive,
            checksum: String(repeating: "a", count: 64), byteSize: 123,
            storageKey: "acme/tool/9.9.9/source-archive-\(String(repeating: "a", count: 64)).zip")
        try await artifact.create(on: app.db)
        return try artifact.requireID()
    }

    func testUsageInvoicesExcludeHistoricalAndOpenMonthUsage() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.invoiceJob(app) else { return }
            let now = Date(), calendar = BillingController.calendar
            let current = calendar.dateInterval(of: .month, for: now)!.start
            let previous = calendar.date(byAdding: .month, value: -1, to: current)!
            let sub = try await self.renewalSubscription(app, org: org, end: calendar.date(byAdding: .month, value: 1, to: current)!)
            sub.currentPeriodStart = previous
            try await sub.update(on: app.db)
            let artifact = try await self.usageArtifact(app)
            let ledger = FluentTransferLedger(database: app.db)
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 200_000_000_000, at: previous)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("UPDATE organization_subscriptions SET overage_enabled_at = \(bind: previous.addingTimeInterval(86_400)) WHERE id = \(bind: sub.requireID())").run()
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 100_000_000_001, at: previous.addingTimeInterval(2 * 86_400))
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 500_000_000_000, at: current)
            _ = try await JobScheduler.run(job, on: app.db, at: now)
            let rows = try await sql.raw("SELECT environment, revision, transfer_bytes, amount_won, collected_won FROM billing_usage_invoices ORDER BY revision").all(decoding: UsageInvoiceRow.self)
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows.first?.transfer_bytes, 100_000_000_001)
            XCTAssertEqual(rows.first?.amount_won, 100)
            XCTAssertEqual(rows.first?.collected_won, 0)
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty, "Issuing an invoice must not pretend it has been collected")
        }
    }

    func testUsageInvoicesApplyOnlyTheIncrementalMonthlyRoundingAndIsolateEnvironment() async throws {
        try await withDB { app, org, _ in
            guard let job = try self.invoiceJob(app) else { return }
            let now = Date(), calendar = BillingController.calendar
            let current = calendar.dateInterval(of: .month, for: now)!.start
            let previous = calendar.date(byAdding: .month, value: -1, to: current)!
            let sub = try await self.renewalSubscription(app, org: org, end: calendar.date(byAdding: .month, value: 1, to: current)!)
            sub.currentPeriodStart = previous
            try await sub.update(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("UPDATE organization_subscriptions SET overage_enabled_at = \(bind: previous) WHERE id = \(bind: sub.requireID())").run()
            let artifact = try await self.usageArtifact(app), ledger = FluentTransferLedger(database: app.db)
            for (index, bytes) in [Int64(100_000_000_001), 500_000_000, 500_000_000].enumerated() {
                try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: bytes, at: previous.addingTimeInterval(Double(index) * 86_400))
                _ = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(Double(index) * 3600))
            }
            _ = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(4 * 3600))
            let rows = try await sql.raw("SELECT environment, revision, transfer_bytes, amount_won, collected_won FROM billing_usage_invoices ORDER BY revision").all(decoding: UsageInvoiceRow.self)
            XCTAssertEqual(rows.map(\.revision), [1, 2, 3])
            XCTAssertEqual(rows.map(\.amount_won), [100, 0, 100])
            XCTAssertEqual(rows.reduce(0) { $0 + $1.amount_won }, 200)
            try await sql.raw("UPDATE organization_subscriptions SET environment = 'live' WHERE id = \(bind: sub.requireID())").run()
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 200_000_000_000, at: previous.addingTimeInterval(4 * 86_400))
            _ = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(5 * 3600))
            let live = try await sql.raw("SELECT environment, revision, transfer_bytes, amount_won, collected_won FROM billing_usage_invoices WHERE environment = 'live'").all(decoding: UsageInvoiceRow.self)
            XCTAssertEqual(live.count, 1)
            XCTAssertEqual(live.first?.revision, 1)
            XCTAssertEqual(live.first?.amount_won, 10_000)
        }
    }

    func testUsageInvoicesKeepCanceledPaidUsageWithoutUsingTheDeletedKey() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.invoiceJob(app) else { return }
            let now = Date(), calendar = BillingController.calendar
            let current = calendar.dateInterval(of: .month, for: now)!.start
            let previous = calendar.date(byAdding: .month, value: -1, to: current)!
            let sub = try await self.renewalSubscription(app, org: org, end: current, status: .canceled)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("UPDATE organization_subscriptions SET overage_enabled_at = \(bind: previous), billing_key = NULL WHERE id = \(bind: sub.requireID())").run()
            let artifact = try await self.usageArtifact(app), ledger = FluentTransferLedger(database: app.db)
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 101_000_000_000, at: previous)
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 200_000_000_000, at: current)
            _ = try await JobScheduler.run(job, on: app.db, at: now)
            let rows = try await sql.raw("SELECT environment, revision, transfer_bytes, amount_won, collected_won FROM billing_usage_invoices").all(decoding: UsageInvoiceRow.self)
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows.first?.amount_won, 100)
            XCTAssertEqual(rows.first?.collected_won, 0)
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.status, .canceled)
            XCTAssertNil(unchanged?.billingKey)
        }
    }
}


extension TossBillingDBTests {
    func testUsageInvoicesRetainTheDebtAfterOrganizationDeletion() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.invoiceJob(app) else { return }
            let now = Date(), calendar = BillingController.calendar
            let current = calendar.dateInterval(of: .month, for: now)!.start
            let previous = calendar.date(byAdding: .month, value: -1, to: current)!
            let sub = try await self.renewalSubscription(app, org: org, end: current)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("UPDATE organization_subscriptions SET overage_enabled_at = \(bind: previous) WHERE id = \(bind: sub.requireID())").run()
            let artifact = try await self.usageArtifact(app), ledger = FluentTransferLedger(database: app.db)
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 101_000_000_000, at: previous)
            try await sql.raw("DELETE FROM organizations WHERE id = \(bind: org)").run()
            _ = try await JobScheduler.run(job, on: app.db, at: now)
            let rows = try await sql.raw("SELECT environment, revision, transfer_bytes, amount_won, collected_won FROM billing_usage_invoices WHERE organization_id = \(bind: org)").all(decoding: UsageInvoiceRow.self)
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows.first?.amount_won, 100)
            XCTAssertEqual(rows.first?.collected_won, 0)
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }
}


extension TossBillingDBTests {
    func testUsageInvoicesTrackFutureProUsageWithoutAnotherAuthorization() async throws {
        try await withDB { app, org, fake in
            guard try self.invoiceJob(app) != nil else { return }
            let now = Date(), calendar = BillingController.calendar
            let current = calendar.dateInterval(of: .month, for: now)!.start
            let sub = try await self.renewalSubscription(app, org: org, end: calendar.date(byAdding: .month, value: 1, to: current)!)
            XCTAssertNotNil(sub.overageEnabledAt)
            let artifact = try await self.usageArtifact(app), ledger = FluentTransferLedger(database: app.db)
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 123, at: now.addingTimeInterval(1))
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            struct Count: Decodable { let count: Int }
            let rows = try await sql.raw("SELECT COUNT(*)::int AS count FROM billing_usage_entries WHERE organization_id = \(bind: org)").all(decoding: Count.self)
            XCTAssertEqual(rows.first?.count, 1)
            let issues = await fake.issues, orders = await fake.orders
            XCTAssertEqual(issues, 0)
            XCTAssertTrue(orders.isEmpty)
        }
    }
}


extension TossBillingDBTests {
    func testUsageInvoicesMigrationDoesNotBackBillExistingProRecords() async throws {
        try await withDB { app, org, _ in
            guard try self.invoiceJob(app) != nil else { return }
            let now = Date(), calendar = BillingController.calendar
            let current = calendar.dateInterval(of: .month, for: now)!.start
            let previous = calendar.date(byAdding: .month, value: -1, to: current)!
            let sub = try await self.renewalSubscription(app, org: org, end: current)
            let artifact = try await self.usageArtifact(app)
            try await app.db.transaction { tx in
                let sql = try XCTUnwrap(tx as? any SQLDatabase)
                try await CreateBillingUsageInvoices().revert(on: tx)
                try await sql.raw("""
                    INSERT INTO transfer_records (id, organization_id, artifact_id, requester, bucket_start, bytes, created_at)
                    VALUES (\(bind: UUID()), \(bind: org), \(bind: artifact), 'anonymous', \(bind: previous), 200000000000, \(bind: previous))
                    """).run()
                try await CreateBillingUsageInvoices().prepare(on: tx)
                struct Cutover: Decodable { let matches: Bool }
                let rows = try await sql.raw("SELECT overage_enabled_at = transaction_timestamp() AS matches FROM organization_subscriptions WHERE id = \(bind: sub.requireID())").all(decoding: Cutover.self)
                XCTAssertEqual(rows.first?.matches, true)
                try await BillingUsageInvoiceJob().run(tx)
                struct Count: Decodable { let count: Int }
                let invoices = try await sql.raw("SELECT COUNT(*)::int AS count FROM billing_usage_invoices").all(decoding: Count.self)
                let records = try await sql.raw("SELECT COUNT(*)::int AS count FROM transfer_records WHERE organization_id = \(bind: org)").all(decoding: Count.self)
                XCTAssertEqual(invoices.first?.count, 0)
                XCTAssertEqual(records.first?.count, 1)
            }
        }
    }
}


extension TossBillingDBTests {
    private func usageCollectionJob(_ app: Application) throws -> (any ScheduledJob)? {
        let job = try configuredBillingJobs(app).first { $0.name == "billing-usage-collection" }
        if job == nil { XCTFail("Usage collection job is not registered") }
        return job
    }

    private func unpaidUsageInvoice(_ app: Application, org: UUID, amount: Int = 100, environment: String = "test", revision: Int = 1) async throws -> BillingUsageInvoice {
        let now = Date(), calendar = BillingController.calendar
        let end = calendar.dateInterval(of: .month, for: now)!.start
        let start = calendar.date(byAdding: .month, value: -1, to: end)!
        let invoice = BillingUsageInvoice()
        invoice.usageAuthorizationID = try await BillingController.subscription(org, on: app.db)?.usageAuthorizationID
        invoice.organizationID = org; invoice.environment = environment; invoice.period = BillingController.period(start)
        invoice.revision = revision; invoice.periodStart = start; invoice.periodEnd = end
        invoice.transferBytes = 100_000_000_000 + Int64(amount / 100 * revision) * 1_000_000_000
        invoice.includedBytes = 100_000_000_000; invoice.ratePerGBWon = 100
        invoice.previousAmountWon = amount * (revision - 1); invoice.amountWon = amount; invoice.issuedAt = now
        try await invoice.create(on: app.db)
        return invoice
    }

    func testUsageCollectionSettlesOnceWithoutExtendingSubscription() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            let end = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400)
            let sub = try await self.renewalSubscription(app, org: org, end: end)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            await fake.setOnCharge {
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    let rows = try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext(\(bind: "billing:" + org.uuidString))) AS acquired").all()
                    XCTAssertEqual(try rows.first?.decode(column: "acquired", as: Bool.self), true)
                }
            }
            let now = Date()
            _ = try await JobScheduler.run(job, on: app.db, at: now)
            _ = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(60))
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(paid?.collectedWon, 100)
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.currentPeriodStart, sub.currentPeriodStart)
            XCTAssertEqual(unchanged?.currentPeriodEnd, sub.currentPeriodEnd)
            XCTAssertEqual(unchanged?.status, .active)
            let orders = await fake.orders, amounts = await fake.chargedAmounts
            XCTAssertEqual(orders.count, 1)
            XCTAssertEqual(orders.first.flatMap { amounts[$0] }, 100)
        }
    }

    func testUsageCollectionLostResponseReconcilesWithoutAnotherCharge() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            _ = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            await fake.setLoseResponse(true)
            _ = try await JobScheduler.run(job, on: app.db)
            let unpaid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(unpaid?.collectedWon, 0)
            try await Self.reconcile(app)
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(paid?.collectedWon, 100)
            let orders = await fake.orders, lookups = await fake.lookups
            XCTAssertEqual(orders.count, 1)
            XCTAssertEqual(lookups, orders)
        }
    }

    func testUsageCollectionFailureDoesNotChangeSubscriptionEntitlement() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            let sub = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            await fake.setChargeFails(true)
            let now = Date()
            _ = try await JobScheduler.run(job, on: app.db, at: now)
            _ = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(60))
            let unpaid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unpaid?.collectedWon, 0)
            XCTAssertEqual(unchanged?.status, .active)
            XCTAssertEqual(unchanged?.tier, .pro)
            XCTAssertEqual(unchanged?.currentPeriodEnd, sub.currentPeriodEnd)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1, "An unknown/failed order must not be resent every minute")
        }
    }

    func testUsageCollectionNeverUsesACanceledOrganizationsDeletedKey() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            let sub = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400), status: .canceled)
            sub.billingKey = nil
            try await sub.update(on: app.db)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            _ = try await JobScheduler.run(job, on: app.db)
            let unpaid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(unpaid?.collectedWon, 0)
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testUsageCollectionPaidResponseDuringCancellationDoesNotResurrectSubscription() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            let sub = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            await fake.setOnCharge {
                try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                    afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            }
            _ = try await JobScheduler.run(job, on: app.db)
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(paid?.collectedWon, 100)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertNil(canceled?.billingKey)
            XCTAssertEqual(canceled?.currentPeriodEnd, sub.currentPeriodEnd)
            let orders = await fake.orders, refunds = await fake.refunds
            XCTAssertEqual(orders.count, 1)
            XCTAssertTrue(refunds.isEmpty, "Payment for consumed usage does not purchase a new subscription period")
        }
    }

    func testUsageCollectionProviderSuccessSurvivesInvoiceCommitFailure() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            _ = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE billing_usage_invoices ADD CONSTRAINT reject_usage_collection CHECK (collected_won = 0)").run()
            _ = try await JobScheduler.run(job, on: app.db)
            let unpaid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(unpaid?.collectedWon, 0)
            try await sql.raw("ALTER TABLE billing_usage_invoices DROP CONSTRAINT reject_usage_collection").run()
            try await Self.reconcile(app)
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(paid?.collectedWon, 100)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testUsageCollectionSelectionMustCommitBeforeContactingProvider() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            _ = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            _ = try await self.unpaidUsageInvoice(app, org: org)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE job_runs ADD CONSTRAINT reject_usage_selection CHECK (job <> 'billing-usage-collection')").run()
            do {
                _ = try await JobScheduler.run(job, on: app.db)
                XCTFail("A failed selection transaction must prevent provider calls")
            } catch {}
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
            try await sql.raw("ALTER TABLE job_runs DROP CONSTRAINT reject_usage_selection").run()
        }
    }
}


extension TossBillingDBTests {
    private static func usageReconcile(_ app: Application, fake: FakeToss, at: Date) async throws {
        var job = BillingReconciliationJob(database: app.db, client: fake, logger: app.logger)
        job.now = { at }
        _ = try await JobScheduler.run(job, on: app.db, at: at)
    }

    func testUsageCollectionRefundsCreditTheInvoiceWithoutCancelingSubscription() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            let end = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400)
            _ = try await self.renewalSubscription(app, org: org, end: end)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            _ = try await JobScheduler.run(job, on: app.db)
            let order = BillingUsageCollection.orderID(try invoice.requireID())
            let at = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            for (index, balance) in [50, 0].enumerated() {
                let status = balance == 0 ? "CANCELED" : "PARTIAL_CANCELED"
                await fake.setLookupOverride(TossPayment(paymentKey: "synthetic-payment-fixture", orderId: order,
                    mId: "synthetic-merchant", currency: "KRW", type: "BILLING", method: "카드", totalAmount: 100,
                    balanceAmount: balance, status: status))
                let when = at.addingTimeInterval(Double(index) * 120)
                let body = try JSONSerialization.data(withJSONObject: ["eventId": "synthetic-usage-refund-\(index)", "eventType": "PAYMENT_STATUS_CHANGED",
                    "createdAt": ISO8601DateFormatter().string(from: when),
                    "data": ["orderId": order, "status": status, "totalAmount": 100, "balanceAmount": balance]])
                try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
                    req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
                    req.headers.add(name: "tosspayments-webhook-signature", value: Self.signature(body))
                    req.body.writeBytes(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                let beforeLookup = try await BillingUsageInvoice.find(invoice.id, on: app.db)
                XCTAssertEqual(beforeLookup?.collectedWon, index == 0 ? 100 : 50, "Webhook data is only a hint for invoice payments")
                try await Self.usageReconcile(app, fake: fake, at: when)
                let reconciled = try await BillingUsageInvoice.find(invoice.id, on: app.db)
                XCTAssertEqual(reconciled?.collectedWon, balance)
                XCTAssertEqual(reconciled?.creditedWon, 100 - balance)
                let subscription = try await BillingController.subscription(org, on: app.db)
                XCTAssertEqual(subscription?.status, .active)
                XCTAssertEqual(subscription?.tier, .pro)
                XCTAssertEqual(subscription?.currentPeriodEnd, end)
            }
            _ = try await JobScheduler.run(job, on: app.db, at: at.addingTimeInterval(300))
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1, "A credited invoice must never be automatically collected again")
        }
    }

    func testUsageCollectionRetriesTheSameOrderAtMostOnceADay() async throws {
        try await withDB { app, org, fake in
            guard try self.usageCollectionJob(app) != nil else { return }
            let at = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            let sub = try await self.renewalSubscription(app, org: org, end: at.addingTimeInterval(2 * 86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            await fake.setChargeFails(true)
            for offset in [0.0, 60.0, 86_400.0] {
                if offset == 86_400 { await fake.setChargeFails(false) }
                let when = at.addingTimeInterval(offset)
                let job = BillingUsageCollectionJob(database: app.db, client: fake, logger: app.logger, now: { when })
                _ = try await JobScheduler.run(job, on: app.db, at: when)
            }
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 2)
            XCTAssertEqual(Set(orders), [BillingUsageCollection.orderID(try invoice.requireID())])
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(paid?.collectedWon, 100)
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.currentPeriodEnd, sub.currentPeriodEnd)
        }
    }

    func testUsageCollectionIsolatesOrganizationsAndNeverSendsLiveInvoicesToTestClient() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            let end = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400)
            let first = try await self.renewalSubscription(app, org: org, end: end)
            let invoiceA = try await self.unpaidUsageInvoice(app, org: org)
            let liveInvoice = try await self.unpaidUsageInvoice(app, org: org, amount: 300, environment: "live")
            let other = try Organization(name: "Other usage", slug: "other-usage")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            _ = try await self.renewalSubscription(app, org: otherID, end: end)
            let invoiceB = try await self.unpaidUsageInvoice(app, org: otherID, amount: 200)
            await fake.failCustomer(first.customerKey)
            _ = try await JobScheduler.run(job, on: app.db)
            let a = try await BillingUsageInvoice.find(invoiceA.id, on: app.db)
            let b = try await BillingUsageInvoice.find(invoiceB.id, on: app.db)
            let live = try await BillingUsageInvoice.find(liveInvoice.id, on: app.db)
            XCTAssertEqual(a?.collectedWon, 0)
            XCTAssertEqual(b?.collectedWon, 200)
            XCTAssertEqual(live?.collectedWon, 0)
            let orders = await fake.orders
            XCTAssertEqual(Set(orders), [BillingUsageCollection.orderID(try invoiceA.requireID()), BillingUsageCollection.orderID(try invoiceB.requireID())])
        }
    }

    func testUsageCollectionRetainsAPaidReceiptWhenOrganizationIsDeletedInFlight() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            _ = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            await fake.setOnCharge {
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                try await sql.raw("DELETE FROM organizations WHERE id = \(bind: org)").run()
            }
            _ = try await JobScheduler.run(job, on: app.db)
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            let missing = try await Organization.find(org, on: app.db)
            XCTAssertNil(missing)
            XCTAssertEqual(paid?.collectedWon, 100)
            let attempts = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).all()
            XCTAssertEqual(attempts.count, 1)
            XCTAssertEqual(attempts.first?.paymentStatus, "paid")
            XCTAssertNotNil(attempts.first?.providerReceipt)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }
}


extension TossBillingDBTests {
    func testDetachedKeyCleanupRetriesFailedCancellationAfterCommit() async throws {
        try await withDB { app, org, fake in
            let end = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400)
            _ = try await self.renewalSubscription(app, org: org, end: end)
            await fake.setDeleteFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let rows = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).filter(\.$state == "cleanup").all()
            guard let intent = rows.first else { XCTFail("Canceled billing key must retain a cleanup intent"); return }
            XCTAssertEqual(rows.count, 1)
            XCTAssertNotNil(intent.billingKey)
            XCTAssertNil(intent.actorID)
            try await app.test(.GET, "api/orgs/\(org)/billing/confirmations/\(try intent.requireID())", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            await fake.setDeleteFails(false)
            await fake.setOnDelete {
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    let result = try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext(\(bind: "billing:" + org.uuidString))) AS acquired").first()
                    XCTAssertEqual(try result?.decode(column: "acquired", as: Bool.self), true)
                }
            }
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let closed = try await BillingConfirmation.find(intent.id, on: app.db)
            XCTAssertEqual(closed?.state, "closed")
            XCTAssertNil(closed?.billingKey)
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertEqual(canceled?.currentPeriodEnd, end)
            let deletes = await fake.deleted
            XCTAssertEqual(deletes, ["synthetic-renewal-key", "synthetic-renewal-key"])
        }
    }

    func testDetachedKeyCleanupPersistsAcrossOrganizationDeletion() async throws {
        try await withDB { app, org, fake in
            _ = try await self.renewalSubscription(app, org: org, end: Date().addingTimeInterval(86_400))
            await fake.setDeleteFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let rows = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).filter(\.$state == "cleanup").all()
            guard let intent = rows.first else { XCTFail("Detached key was lost before organization deletion"); return }
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("DELETE FROM organizations WHERE id = \(bind: org)").run()
            await fake.setDeleteFails(false)
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let closed = try await BillingConfirmation.find(intent.id, on: app.db)
            XCTAssertEqual(closed?.state, "closed")
            XCTAssertNil(closed?.billingKey)
            let deletes = await fake.deleted
            XCTAssertEqual(deletes.count, 2)
        }
    }

    func testDetachedKeyCleanupDoesNotUseRotatedCredentials() async throws {
        try await withDB { app, org, fake in
            _ = try await self.renewalSubscription(app, org: org, end: Date().addingTimeInterval(86_400))
            await fake.setDeleteFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let rows = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).filter(\.$state == "cleanup").all()
            guard let intent = rows.first else { XCTFail("Detached key has no credential-bound recovery record"); return }
            let rotated = FakeToss(credentialID: "synthetic-rotated-cleanup")
            app.tossClient = rotated
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let pending = try await BillingConfirmation.find(intent.id, on: app.db)
            XCTAssertEqual(pending?.state, "cleanup")
            XCTAssertNotNil(pending?.billingKey)
            let deletes = await rotated.deleted
            XCTAssertTrue(deletes.isEmpty)
        }
    }

    func testDetachedKeyCleanupQueuesRefundWithoutProviderIOInWebhook() async throws {
        try await withDB { app, org, fake in
            let sub = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = org; attempt.orderID = "synthetic-detached-refund"
            attempt.periodStart = sub.currentPeriodStart; attempt.periodEnd = sub.currentPeriodEnd
            attempt.completed = true; attempt.paymentStatus = "paid"; attempt.balanceWon = 9900
            try await attempt.create(on: app.db)
            let body = try JSONSerialization.data(withJSONObject: ["eventId": "synthetic-detached-refund-event", "eventType": "PAYMENT_STATUS_CHANGED",
                "createdAt": ISO8601DateFormatter().string(from: Date()),
                "data": ["orderId": attempt.orderID, "status": "CANCELED", "totalAmount": 9900, "balanceAmount": 0]])
            try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
                req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
                req.headers.add(name: "tosspayments-webhook-signature", value: Self.signature(body))
                req.body.writeBytes(body)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertNil(canceled?.billingKey)
            let rows = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).filter(\.$state == "cleanup").all()
            XCTAssertEqual(rows.count, 1)
            let before = await fake.deleted
            XCTAssertTrue(before.isEmpty)
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let deletes = await fake.deleted
            XCTAssertEqual(deletes, ["synthetic-renewal-key"])
        }
    }
}


extension TossBillingDBTests {
    func testDetachedKeyCleanupFindsLegacyCanceledKeys() async throws {
        try await withDB { app, org, fake in
            _ = try await self.renewalSubscription(app, org: org, end: Date().addingTimeInterval(86_400), status: .canceled)
            try await Self.runCleanup(app, at: Date())
            let subscription = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(subscription?.status, .canceled)
            XCTAssertNil(subscription?.billingKey)
            let records = try await BillingConfirmation.query(on: app.db).filter(\.$organizationID == org).all()
            XCTAssertEqual(records.count, 1)
            XCTAssertNil(records.first?.actorID)
            XCTAssertEqual(records.first?.state, "closed")
            XCTAssertNil(records.first?.billingKey)
            let deletes = await fake.deleted
            XCTAssertEqual(deletes, ["synthetic-renewal-key"])
        }
    }
}


extension TossBillingDBTests {
    func testDetachedKeyCleanupRevokesReadyRegistrationOnCancellation() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let revoked = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(revoked?.state, "cleanup")
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let closed = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(closed?.state, "closed")
            XCTAssertNil(closed?.billingKey)
            let orders = await fake.orders, deletes = await fake.deleted
            XCTAssertTrue(orders.isEmpty)
            XCTAssertEqual(deletes, ["synthetic-billing-fixture"])
        }
    }
}


extension TossBillingDBTests {
    func testConfirmationCannotRaceAnInFlightRenewal() async throws {
        try await withDB { app, org, fake in
            let at = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            _ = try await self.renewalSubscription(app, org: org, end: at.addingTimeInterval(-3600), status: .pastDue)
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setOnCharge {
                let orders = await fake.orders
                if orders.count == 1 {
                    try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                        Self.session(&req)
                        try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
                    }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
                }
            }
            try await self.renew(app, fake: fake, at: at)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1, "A ready new-card review must not start a second charge while renewal is in flight")
            let paid = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).filter(\.$paymentStatus == "paid").count()
            XCTAssertEqual(paid, 1)
            let unused = try await BillingConfirmation.find(quote.id, on: app.db)
            XCTAssertEqual(unused?.state, "ready")
        }
    }
}


extension TossBillingDBTests {
    func testCancellationWaitingForBillingLockObservesOwnerRevocation() async throws {
        try await withDB { app, org, fake in
            _ = try await self.renewalSubscription(app, org: org, end: Date().addingTimeInterval(86_400))
            let memberships = try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$role == .owner).all()
            let original = try XCTUnwrap(memberships.first)
            let replacement = User(email: "replacement-billing-owner@fixture.invalid", name: "Replacement owner")
            try await replacement.create(on: app.db)
            try await Membership(userID: replacement.requireID(), organizationID: org, role: .owner).create(on: app.db)
            let request = try await app.db.transaction { tx -> Task<Void, Error> in
                try await BillingController.lock(org, on: tx)
                let request = Task<Void, Error> {
                    _ = try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                        afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
                }
                do {
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    struct Waiting: Decodable { let waiting: Bool }
                    var waiting = false
                    let deadline = Date().addingTimeInterval(10)
                    while Date() < deadline {
                        try await sql.raw("SELECT pg_stat_clear_snapshot()").run()
                        waiting = try await sql.raw("""
                            SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE pid <> pg_backend_pid()
                              AND wait_event = 'advisory' AND query LIKE '%pg_advisory_xact_lock%') AS waiting
                            """).first(decoding: Waiting.self)?.waiting == true
                        if waiting { break }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    guard waiting else { request.cancel(); throw Abort(.requestTimeout, reason: "Cancellation did not reach its billing lock") }
                    original.role = .member
                    try await original.update(on: tx)
                    return request
                } catch {
                    request.cancel()
                    throw error
                }
            }
            try await request.value
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.status, .active)
            XCTAssertNotNil(unchanged?.billingKey)
            let deletes = await fake.deleted
            XCTAssertTrue(deletes.isEmpty)
        }
    }
}


extension TossBillingDBTests {
    private func expiredCanceledSubscription(_ app: Application, org: UUID) async throws -> OrganizationSubscription {
        let end = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 40 * 86_400)
        let row = try await renewalSubscription(app, org: org, end: end, status: .canceled)
        row.billingKey = nil
        try await row.update(on: app.db)
        return row
    }

    func testCanceledStartPaysAfterExpiryWithoutGrantingAccessBeforeReceipt() async throws {
        try await withDB { app, org, fake in
            _ = try await self.expiredCanceledSubscription(app, org: org)
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setOnCharge {
                let pending = try await BillingController.subscription(org, on: app.db)
                XCTAssertEqual(pending?.status, .canceled)
                XCTAssertEqual(pending?.effectiveTier(), .free)
                try await Self.runCleanup(app, at: Date())
                let protected = try await BillingController.subscription(org, on: app.db)
                XCTAssertNotNil(protected?.billingKey, "Cleanup must retain the freshly confirmed in-flight authorization")
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let active = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(active?.status, .active)
            XCTAssertEqual(active?.effectiveTier(), .pro)
            let orders = await fake.orders, deletes = await fake.deleted
            XCTAssertEqual(orders.count, 1)
            XCTAssertTrue(deletes.isEmpty)
        }
    }

    func testCanceledStartLostResponseSurvivesCleanupAndDoesNotRefundTheNewPeriod() async throws {
        try await withDB { app, org, fake in
            _ = try await self.expiredCanceledSubscription(app, org: org)
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setLoseResponse(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            try await Self.reconcile(app)
            let active = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(active?.status, .active)
            XCTAssertEqual(active?.effectiveTier(), .pro)
            let orders = await fake.orders, refunds = await fake.refunds, deletes = await fake.deleted
            XCTAssertEqual(orders.count, 1)
            XCTAssertTrue(refunds.isEmpty)
            XCTAssertTrue(deletes.isEmpty)
        }
    }

    func testCanceledStartCannotReplayAfterAnotherExplicitCancellation() async throws {
        try await withDB { app, org, fake in
            _ = try await self.expiredCanceledSubscription(app, org: org)
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setChargeFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            await fake.setChargeFails(false)
            try await Self.reconcile(app)
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertNil(canceled?.billingKey)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testCanceledStartPaidDuringAnotherCancellationIsCompensated() async throws {
        try await withDB { app, org, fake in
            let original = try await self.expiredCanceledSubscription(app, org: org)
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setOnCharge {
                try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                    afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .accepted) })
            try await Self.reconcile(app)
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertEqual(canceled?.currentPeriodEnd, original.currentPeriodEnd)
            XCTAssertEqual(canceled?.effectiveTier(), .free)
            let orders = await fake.orders, refunds = await fake.refunds
            XCTAssertEqual(orders.count, 1)
            XCTAssertEqual(refunds.count, 1)
        }
    }
}


extension TossBillingDBTests {
    func testUsageInvoiceAPIIsOwnerBoundAndExcludesOtherEnvironment() async throws {
        try await withDB { app, org, fake in
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            let live = try await self.unpaidUsageInvoice(app, org: org, environment: "live")
            let other = try Organization(name: "Foreign invoice", slug: "foreign-invoice")
            try await other.create(on: app.db)
            let foreign = try await self.unpaidUsageInvoice(app, org: other.requireID())
            let path = "api/orgs/\(org)/billing/invoices"
            try await app.test(.GET, path, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
            try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                guard res.status == .ok else { return }
                let page = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                let items = try XCTUnwrap(page["items"] as? [[String: Any]])
                XCTAssertEqual(items.count, 1)
                XCTAssertEqual(UUID(uuidString: items.first?["id"] as? String ?? ""), try invoice.requireID())
                XCTAssertEqual(items.first?["balanceWon"] as? Int, 100)
                XCTAssertEqual(items.first?["status"] as? String, "open")
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                XCTAssertFalse(res.body.string.contains("billingKey"))
                XCTAssertFalse(res.body.string.contains("customerKey"))
            })
            for id in [try live.requireID(), try foreign.requireID()] {
                try await app.test(.GET, path + "/\(id)", beforeRequest: Self.session,
                    afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            }
            let memberships = try await Membership.query(on: app.db).filter(\.$organization.$id == org).all()
            let member = try XCTUnwrap(memberships.first)
            for role: MembershipRole in [.admin, .member] {
                member.role = role; try await member.update(on: app.db)
                try await app.test(.GET, path, beforeRequest: Self.session,
                    afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
                try await app.test(.GET, path + "/\(try invoice.requireID())", beforeRequest: Self.session,
                    afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            }
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testUsageInvoiceAPIDistinguishesCollectedAndCreditedBalances() async throws {
        try await withDB { app, org, fake in
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            let path = "api/orgs/\(org)/billing/invoices/\(try invoice.requireID())"
            for (collected, credited, status) in [(0, 0, "open"), (100, 0, "paid"), (50, 50, "partial_credited"), (0, 100, "credited")] {
                invoice.collectedWon = collected; invoice.creditedWon = credited
                try await invoice.update(on: app.db)
                try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    guard res.status == .ok else { return }
                    let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                    XCTAssertEqual(value["amountWon"] as? Int, 100)
                    XCTAssertEqual(value["collectedWon"] as? Int, collected)
                    XCTAssertEqual(value["creditedWon"] as? Int, credited)
                    XCTAssertEqual(value["balanceWon"] as? Int, 100 - collected - credited)
                    XCTAssertEqual(value["status"] as? String, status)
                })
            }
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testUsageInvoiceAPIPaginatesAndValidatesQuery() async throws {
        try await withDB { app, org, _ in
            let first = try await self.unpaidUsageInvoice(app, org: org)
            let second = try await self.unpaidUsageInvoice(app, org: org, revision: 2)
            let path = "api/orgs/\(org)/billing/invoices"
            for (pageNumber, expected) in [(1, try second.requireID()), (2, try first.requireID())] {
                try await app.test(.GET, path + "?page=\(pageNumber)&perPage=1", beforeRequest: Self.session, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    guard res.status == .ok else { return }
                    let page = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                    let items = try XCTUnwrap(page["items"] as? [[String: Any]])
                    XCTAssertEqual(items.count, 1)
                    XCTAssertEqual(UUID(uuidString: items.first?["id"] as? String ?? ""), expected)
                    XCTAssertEqual(page["page"] as? Int, pageNumber)
                    XCTAssertEqual(page["hasMore"] as? Bool, pageNumber == 1)
                })
            }
            for query in ["page=0", "page=10001", "perPage=0", "perPage=101", "page=no", "perPage=no"] {
                try await app.test(.GET, path + "?" + query, beforeRequest: Self.session,
                    afterResponse: { res async in XCTAssertEqual(res.status, .badRequest) })
            }
        }
    }

    func testUsageInvoiceAPIShowsZeroAmountAsNoCharge() async throws {
        try await withDB { app, org, fake in
            let invoice = try await self.unpaidUsageInvoice(app, org: org, amount: 0)
            try await app.test(.GET, "api/orgs/\(org)/billing/invoices/\(try invoice.requireID())", beforeRequest: Self.session,
                afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    guard res.status == .ok else { return }
                    let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                    XCTAssertEqual(value["status"] as? String, "no_charge")
                    XCTAssertEqual(value["balanceWon"] as? Int, 0)
                })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }
}


extension TossBillingDBTests {
    func testUsageInvoiceAPIKeepsUnknownPaymentProcessingUntilCanonicalLookup() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            _ = try await self.renewalSubscription(app, org: org, end: Date().addingTimeInterval(86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            await fake.setLoseResponse(true)
            _ = try await JobScheduler.run(job, on: app.db)
            let path = "api/orgs/\(org)/billing/invoices/\(try invoice.requireID())"
            try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                guard res.status == .ok else { return }
                let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertEqual(value["status"] as? String, "processing")
                XCTAssertEqual(value["reconciling"] as? Bool, true)
                XCTAssertEqual(value["balanceWon"] as? Int, 100)
            })
            try await Self.reconcile(app)
            try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                guard res.status == .ok else { return }
                let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertEqual(value["status"] as? String, "paid")
                XCTAssertEqual(value["reconciling"] as? Bool, false)
                XCTAssertEqual(value["balanceWon"] as? Int, 0)
            })
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }
}


extension TossBillingDBTests {
    private func preparedInvoice(_ app: Application, org: UUID, invoice: UUID, fake: FakeToss, auth: String = "synthetic-invoice-auth") async throws -> BillingConfirmation? {
        let customer = try await self.customer(app, org: org), capture = ConfirmationCapture()
        await fake.setCardSummary("CARD •••• 1234")
        try await app.test(.POST, "api/orgs/\(org)/billing/invoices/\(invoice)/prepare", beforeRequest: { req in
            Self.session(&req)
            try req.content.encode(BillingController.Authorization(authKey: auth, customerKey: customer))
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            guard res.status == .ok else { return }
            let view = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
            XCTAssertEqual(view["purpose"] as? String, "usage")
            XCTAssertEqual(view["amountWon"] as? Int, 100)
            XCTAssertEqual(UUID(uuidString: view["invoiceID"] as? String ?? ""), invoice)
            let body = try res.content.decode(ConfirmationRequest.self)
            await capture.store(body.confirmationID)
        })
        guard let id = await capture.value() else { return nil }
        return try await BillingConfirmation.find(id, on: app.db)
    }

    func testManualInvoiceRequiresConsentAndDoesNotResumeCanceledSubscription() async throws {
        try await withDB { app, org, fake in
            let sub = try await self.expiredCanceledSubscription(app, org: org)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
            let before = await fake.orders
            XCTAssertTrue(before.isEmpty)
            for _ in 0..<2 {
                try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    guard res.status == .ok else { return }
                    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                    XCTAssertEqual(body["status"] as? String, "paid")
                    XCTAssertEqual(body["balanceWon"] as? Int, 0)
                })
            }
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(paid?.collectedWon, 100)
            let canceled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(canceled?.status, .canceled)
            XCTAssertEqual(canceled?.currentPeriodEnd, sub.currentPeriodEnd)
            XCTAssertNil(canceled?.billingKey)
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let orders = await fake.orders, refunds = await fake.refunds, deletes = await fake.deleted
            XCTAssertEqual(orders.count, 1)
            XCTAssertTrue(refunds.isEmpty)
            XCTAssertEqual(deletes, ["synthetic-billing-fixture"])
        }
    }

    func testManualInvoiceRejectsChangedBalanceBeforeCharging() async throws {
        try await withDB { app, org, fake in
            _ = try await self.expiredCanceledSubscription(app, org: org)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
            invoice.collectedWon = 100; try await invoice.update(on: app.db)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testManualInvoiceUnknownResponseUsesLookupAndRetainsTemporaryKey() async throws {
        try await withDB { app, org, fake in
            _ = try await self.expiredCanceledSubscription(app, org: org)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
            await fake.setLoseResponse(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let before = await fake.deleted
            XCTAssertTrue(before.isEmpty)
            try await Self.reconcile(app)
            try await app.test(.GET, "api/orgs/\(org)/billing/confirmations/\(try quote.requireID())", beforeRequest: Self.session,
                afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    guard res.status == .ok else { return }
                    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                    XCTAssertEqual(body["status"] as? String, "paid")
                })
            let orders = await fake.orders, refunds = await fake.refunds
            XCTAssertEqual(orders.count, 1)
            XCTAssertTrue(refunds.isEmpty)
        }
    }

    func testManualInvoiceReadyQuoteFencesAutomaticCollection() async throws {
        try await withDB { app, org, fake in
            let sub = try await self.renewalSubscription(app, org: org, end: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400))
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
            guard let job = try self.usageCollectionJob(app) else { return }
            _ = try await JobScheduler.run(job, on: app.db)
            let before = await fake.orders
            XCTAssertTrue(before.isEmpty)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.billingKey, sub.billingKey)
            XCTAssertEqual(unchanged?.status, .active)
            XCTAssertEqual(unchanged?.currentPeriodEnd, sub.currentPeriodEnd)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testManualInvoiceAnotherCancellationRevokesUnknownPaymentAuthorization() async throws {
        try await withDB { app, org, fake in
            _ = try await self.expiredCanceledSubscription(app, org: org)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
            await fake.setChargeFails(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            await fake.setChargeFails(false)
            try await Self.reconcile(app)
            let unpaid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(unpaid?.collectedWon, 0)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }
}


extension TossBillingDBTests {
    func testManualInvoiceSharedKeySurvivesLegacyCleanupUntilItsPaymentFinishes() async throws {
        try await withDB { app, org, fake in
            let sub = try await self.expiredCanceledSubscription(app, org: org)
            sub.billingKey = try fake.cipher.encrypt("synthetic-billing-fixture")
            try await sub.update(on: app.db)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
            await fake.setOnCharge {
                try await Self.runCleanup(app, at: Date())
                let deletes = await fake.deleted
                XCTAssertTrue(deletes.isEmpty, "The processing invoice owns this shared temporary key")
            }
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let deletes = await fake.deleted
            XCTAssertEqual(deletes, ["synthetic-billing-fixture"])
        }
    }

    func testManualInvoicePrepareRejectsForeignEnvironmentAndRevokedOwner() async throws {
        try await withDB { app, org, fake in
            _ = try await self.expiredCanceledSubscription(app, org: org)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            let foreign = try Organization(name: "Foreign manual invoice", slug: "foreign-manual-invoice")
            try await foreign.create(on: app.db)
            let otherInvoice = try await self.unpaidUsageInvoice(app, org: foreign.requireID())
            let liveInvoice = try await self.unpaidUsageInvoice(app, org: org, environment: "live")
            let customer = try await self.customer(app, org: org)
            for id in [try otherInvoice.requireID(), try liveInvoice.requireID()] {
                try await app.test(.POST, "api/orgs/\(org)/billing/invoices/\(id)/prepare", beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(BillingController.Authorization(authKey: "synthetic-denied-invoice-auth", customerKey: customer))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            }
            guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
            let memberships = try await Membership.query(on: app.db).filter(\.$organization.$id == org).all()
            let member = try XCTUnwrap(memberships.first)
            member.role = .admin; try await member.update(on: app.db)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }
}

extension TossBillingDBTests {
    private func seedEstimatedUsage(_ app: Application, org: UUID, environment: String = "test", at: Date, bytes: Int64, authority: UUID? = nil) async throws {
        let sql = try XCTUnwrap(app.db as? any SQLDatabase)
        try await sql.raw("""
            INSERT INTO billing_usage_entries (id, source_key, organization_id, environment, bucket_start, bytes, created_at, usage_authorization_id)
            VALUES (\(bind: UUID()), \(bind: UUID().uuidString), \(bind: org), \(bind: environment),
                    \(bind: at), \(bind: bytes), \(bind: at), \(bind: authority))
            """).run()
    }

    func testSnapshotEstimateExcludesFreeAndPreCutoverUsageWithoutHidingTotalUsage() async throws {
        try await withDB { app, org, fake in
            _ = try await self.customer(app, org: org)
            let artifact = try await self.usageArtifact(app), ledger = FluentTransferLedger(database: app.db)
            let now = Date(), calendar = BillingController.calendar
            let start = calendar.dateInterval(of: .month, for: now)!.start
            try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: 300_000_000_000, at: start)
            let value = try await BillingController.subscription(org, on: app.db)
            let sub = try XCTUnwrap(value)
            sub.tier = .pro; sub.currentPeriodStart = start
            sub.currentPeriodEnd = calendar.date(byAdding: .month, value: 1, to: start)!
            try await sub.update(on: app.db)
            let elapsed = now.timeIntervalSince(start), sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("UPDATE organization_subscriptions SET overage_enabled_at = \(bind: start.addingTimeInterval(elapsed / 2)) WHERE id = \(bind: sub.requireID())").run()
            try await ledger.record(organizationID: org, artifactID: artifact, requester: UUID().uuidString, bytes: 200_000_000_000, at: start.addingTimeInterval(elapsed / 4))
            try await ledger.record(organizationID: org, artifactID: artifact, requester: UUID().uuidString, bytes: 100_000_000_001, at: now)
            let rollup = UsageRollup()
            rollup.$organization.id = org; rollup.period = BillingController.period(now)
            rollup.transferBytes = 600_000_000_001; rollup.storageBytes = 123; rollup.computedAt = now
            try await rollup.create(on: app.db)
            try await app.test(.GET, "api/orgs/\(org)/billing", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let snapshot = try res.content.decode(BillingSnapshot.self)
                XCTAssertEqual(snapshot.tier, .pro)
                XCTAssertEqual(snapshot.transferBytes, 600_000_000_001)
                XCTAssertEqual(snapshot.storageBytes, 123)
                XCTAssertEqual(snapshot.overageWon, 100)
            })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testSnapshotEstimateRetainsExpiredProDebtAndIsolatesUTCMonthEnvironmentAndOrganization() async throws {
        try await withDB { app, org, fake in
            _ = try await self.renewalSubscription(app, org: org, end: Date().addingTimeInterval(-60), status: .canceled)
            let start = BillingController.calendar.dateInterval(of: .month, for: Date())!.start
            let previous = BillingController.calendar.date(byAdding: .month, value: -1, to: start)!
            let next = BillingController.calendar.date(byAdding: .month, value: 1, to: start)!
            try await self.seedEstimatedUsage(app, org: org, at: start, bytes: 100_000_000_001)
            try await self.seedEstimatedUsage(app, org: org, at: previous, bytes: 500_000_000_000)
            try await self.seedEstimatedUsage(app, org: org, at: next, bytes: 500_000_000_000)
            try await self.seedEstimatedUsage(app, org: org, environment: "live", at: start, bytes: 500_000_000_000)
            try await self.seedEstimatedUsage(app, org: UUID(), at: start, bytes: 500_000_000_000)
            try await app.test(.GET, "api/orgs/\(org)/billing", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let snapshot = try res.content.decode(BillingSnapshot.self)
                XCTAssertEqual(snapshot.tier, .free)
                XCTAssertEqual(snapshot.status, .canceled)
                XCTAssertEqual(snapshot.overageWon, 100)
            })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testSnapshotEstimateRoundsOnlyCumulativeBillableGBAndDoesNotCharge() async throws {
        try await withDB { app, org, fake in
            _ = try await self.customer(app, org: org)
            let start = BillingController.calendar.dateInterval(of: .month, for: Date())!.start
            for (bytes, amount): (Int64, Int) in [(100_000_000_000, 0), (1, 100), (999_999_999, 100), (1, 200)] {
                try await self.seedEstimatedUsage(app, org: org, at: start, bytes: bytes)
                try await app.test(.GET, "api/orgs/\(org)/billing", beforeRequest: Self.session, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let snapshot = try res.content.decode(BillingSnapshot.self)
                    XCTAssertEqual(snapshot.overageWon, amount)
                })
            }
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
            let invoices = try await BillingUsageInvoice.query(on: app.db).count()
            XCTAssertEqual(invoices, 0)
        }
    }
}

extension TossBillingDBTests {
    func testResumingCanceledSubscriptionDoesNotAuthorizeOldInvoiceAutomatically() async throws {
        try await withDB { app, org, fake in
            guard let job = try self.usageCollectionJob(app) else { return }
            let end = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 86_400)
            _ = try await self.renewalSubscription(app, org: org, end: end)
            let invoice = try await self.unpaidUsageInvoice(app, org: org)
            try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                               afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let input = try BillingConfirmations.input(quote)
            XCTAssertEqual(input.purpose, "resume")
            XCTAssertEqual(input.amountWon, 0)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let before = await fake.orders
            XCTAssertTrue(before.isEmpty)
            _ = try await JobScheduler.run(job, on: app.db, at: Date())
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty, "Resuming at zero base fee must not silently approve old invoice payment")
            let unpaid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(unpaid?.collectedWon, 0)
            let active = try await BillingController.subscription(org, on: app.db)
            let authority = try XCTUnwrap(active?.usageAuthorizationID)
            XCTAssertEqual(authority, try quote.requireID())
            let explicit = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake)
            let confirmation = try XCTUnwrap(explicit)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: confirmation.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let paid = try await BillingUsageInvoice.find(invoice.id, on: app.db)
            XCTAssertEqual(paid?.collectedWon, 100)
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.usageAuthorizationID, authority)
        }
    }
}

extension TossBillingDBTests {
    func testUsageSegmentsShareOneMonthlyAllowanceAndRounding() async throws {
        let scenarios: [(Int64, Int64, Int64, [Int])] = [
            (60_000_000_000, 10_000_000_000, 50_000_000_000, [0, 0, 2000]),
            (100_000_000_001, 0, 999_999_999, [100, 0]),
        ]
        for (oldBytes, canceledBytes, newBytes, amounts) in scenarios {
            try await withDB { app, org, fake in
                let start = BillingController.calendar.dateInterval(of: .month, for: Date())!.start
                let end = BillingController.calendar.date(byAdding: .month, value: 1, to: start)!
                let sub = try await self.renewalSubscription(app, org: org, end: end)
                let oldAuthority = try XCTUnwrap(sub.usageAuthorizationID)
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                try await sql.raw("UPDATE organization_subscriptions SET overage_enabled_at = \(bind: start) WHERE id = \(bind: sub.requireID())").run()
                let artifact = try await self.usageArtifact(app), ledger = FluentTransferLedger(database: app.db)
                try await ledger.record(organizationID: org, artifactID: artifact, requester: "anonymous", bytes: oldBytes, at: start)
                try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                                   afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                if canceledBytes > 0 {
                    try await ledger.record(organizationID: org, artifactID: artifact, requester: UUID().uuidString, bytes: canceledBytes, at: Date())
                }
                let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
                try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                let active = try await BillingController.subscription(org, on: app.db)
                let newAuthority = try XCTUnwrap(active?.usageAuthorizationID)
                XCTAssertNotEqual(oldAuthority, newAuthority)
                try await ledger.record(organizationID: org, artifactID: artifact, requester: UUID().uuidString, bytes: newBytes, at: Date())
                let invoices = BillingUsageInvoiceJob(now: { end })
                _ = try await JobScheduler.run(invoices, on: app.db, at: end)
                _ = try await JobScheduler.run(invoices, on: app.db, at: end.addingTimeInterval(3600))
                let rows = try await BillingUsageInvoice.query(on: app.db).sort(\.$revision).all()
                XCTAssertEqual(rows.map(\.amountWon), amounts)
                XCTAssertEqual(rows.first?.usageAuthorizationID, oldAuthority)
                XCTAssertEqual(rows.last?.usageAuthorizationID, newAuthority)
                XCTAssertEqual(rows.last?.transferBytes, oldBytes + canceledBytes + newBytes)
                let collection = BillingUsageCollectionJob(database: app.db, client: fake, logger: app.logger, now: { end })
                _ = try await JobScheduler.run(collection, on: app.db, at: end)
                let orders = await fake.orders, charged = await fake.chargedAmounts
                XCTAssertEqual(orders.count, amounts.last! > 0 ? 1 : 0)
                if let order = orders.first { XCTAssertEqual(charged[order], amounts.last) }
                let old = try await BillingUsageInvoice.find(rows.first?.id, on: app.db)
                XCTAssertEqual(old?.collectedWon, 0)
            }
        }
    }

    func testUsageSegmentSourceAssignmentRollsBackWithInvoiceFailure() async throws {
        try await withDB { app, org, _ in
            let current = BillingController.calendar.dateInterval(of: .month, for: Date())!.start
            let previous = BillingController.calendar.date(byAdding: .month, value: -1, to: current)!
            try await self.seedEstimatedUsage(app, org: org, at: previous, bytes: 100_000_000_001)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("CREATE FUNCTION reject_segment_invoice() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'synthetic invoice failure'; END $$").run()
            try await sql.raw("CREATE TRIGGER reject_segment_invoice BEFORE INSERT ON billing_usage_invoices FOR EACH ROW EXECUTE FUNCTION reject_segment_invoice()").run()
            let job = BillingUsageInvoiceJob(now: { current })
            do { _ = try await JobScheduler.run(job, on: app.db, at: current); XCTFail("Invoice failure was ignored") }
            catch {}
            struct Count: Decodable { let count: Int }
            let pending = try await sql.raw("SELECT COUNT(*)::integer AS count FROM billing_usage_invoice_entries").first(decoding: Count.self)
            XCTAssertEqual(pending?.count, 0)
            try await sql.raw("DROP TRIGGER reject_segment_invoice ON billing_usage_invoices").run()
            try await sql.raw("DROP FUNCTION reject_segment_invoice()").run()
            _ = try await JobScheduler.run(job, on: app.db, at: current)
            let rows = try await BillingUsageInvoice.query(on: app.db).all()
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows.first?.amountWon, 100)
            let assigned = try await sql.raw("SELECT COUNT(*)::integer AS count FROM billing_usage_invoice_entries").first(decoding: Count.self)
            XCTAssertEqual(assigned?.count, 1)
        }
    }
}

extension TossBillingDBTests {
    func testUsageInvoiceAPIDisplaysSettlementModeAndActualUsageRangeWithoutAuthoritySecrets() async throws {
        try await withDB { app, org, fake in
            let current = BillingController.calendar.dateInterval(of: .month, for: Date())!.start
            let next = BillingController.calendar.date(byAdding: .month, value: 1, to: current)!
            let day = BillingController.calendar.date(byAdding: .day, value: -2, to: current)!
            let sub = try await self.renewalSubscription(app, org: org, end: next)
            let active = try XCTUnwrap(sub.usageAuthorizationID), retired = UUID()
            sub.usageAuthorizedAt = day.addingTimeInterval(1800)
            try await sub.update(on: app.db)
            try await self.seedEstimatedUsage(app, org: org, at: day.addingTimeInterval(600), bytes: 100_000_000_000, authority: retired)
            try await self.seedEstimatedUsage(app, org: org, at: day.addingTimeInterval(1200), bytes: 1, authority: retired)
            try await self.seedEstimatedUsage(app, org: org, at: day.addingTimeInterval(1500), bytes: 0)
            try await self.seedEstimatedUsage(app, org: org, at: day.addingTimeInterval(1800), bytes: 1_000_000_000, authority: active)
            _ = try await JobScheduler.run(BillingUsageInvoiceJob(now: { current }), on: app.db, at: current)
            try await app.test(.GET, "api/orgs/\(org)/billing/invoices", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                let rows = try XCTUnwrap(body["items"] as? [[String: Any]]).sorted { ($0["revision"] as? Int ?? 0) < ($1["revision"] as? Int ?? 0) }
                XCTAssertEqual(rows.count, 3)
                XCTAssertEqual(rows.compactMap { $0["settlementMode"] as? String }, ["confirmation_required", "settled", "automatic"])
                XCTAssertEqual(rows.compactMap { ($0["usageTransferBytes"] as? NSNumber)?.int64Value }, [100_000_000_001, 0, 1_000_000_000])
                let formatter = ISO8601DateFormatter()
                XCTAssertEqual((rows.first?["firstUsageAt"] as? String).map { String($0.prefix(19)) }, String(formatter.string(from: day.addingTimeInterval(600)).prefix(19)))
                XCTAssertEqual((rows.first?["lastUsageAt"] as? String).map { String($0.prefix(19)) }, String(formatter.string(from: day.addingTimeInterval(1200)).prefix(19)))
                for secret in [active.uuidString, retired.uuidString, "usageAuthorizationID", "usage_authorization_id", "billingKey", "customerKey"] {
                    XCTAssertFalse(res.body.string.lowercased().contains(secret.lowercased()))
                }
            })
            let rows = try await BillingUsageInvoice.query(on: app.db).sort(\.$revision).all()
            let newest = try XCTUnwrap(rows.last)
            let dispatch = try await BillingUsageCollection.prepare(newest.requireID(), database: app.db, client: fake, at: Date())
            XCTAssertNotNil(dispatch)
            try await app.test(.GET, "api/orgs/\(org)/billing/invoices/\(try newest.requireID())", beforeRequest: Self.session, afterResponse: { res async throws in
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertEqual(body["settlementMode"] as? String, "processing")
                XCTAssertEqual(body["reconciling"] as? Bool, true)
            })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }

    func testConcurrentUsageIssuersDoNotDuplicateSharedMonthlyDebt() async throws {
        try await withDB { app, org, _ in
            let current = BillingController.calendar.dateInterval(of: .month, for: Date())!.start
            let previous = BillingController.calendar.date(byAdding: .month, value: -1, to: current)!
            try await self.seedEstimatedUsage(app, org: org, at: previous, bytes: 100_000_000_001)
            let job = BillingUsageInvoiceJob(now: { current })
            async let first = JobScheduler.run(job, on: app.db, at: current)
            async let second = JobScheduler.run(job, on: app.db, at: current.addingTimeInterval(3600))
            let (firstRan, secondRan) = try await (first, second)
            XCTAssertTrue(firstRan || secondRan)
            if !firstRan {
                let retried = try await JobScheduler.run(job, on: app.db, at: current)
                XCTAssertTrue(retried)
            }
            if !secondRan {
                let retried = try await JobScheduler.run(job, on: app.db, at: current.addingTimeInterval(3600))
                XCTAssertTrue(retried)
            }
            let invoices = try await BillingUsageInvoice.query(on: app.db).all()
            XCTAssertEqual(invoices.count, 1)
            XCTAssertEqual(invoices.first?.amountWon, 100)
            let runs = try await JobRun.query(on: app.db).filter(\.$job == job.name).count()
            XCTAssertEqual(runs, 2)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            struct Count: Decodable { let count: Int }
            let claimed = try await sql.raw("SELECT COUNT(*)::integer AS count FROM billing_usage_invoice_entries").first(decoding: Count.self)
            XCTAssertEqual(claimed?.count, 1)
        }
    }
}

extension TossBillingDBTests {
    func testManualInvoiceReviewIdentifiesItsUsageSegmentBeforePayment() async throws {
        try await withDB { app, org, fake in
            let current = BillingController.calendar.dateInterval(of: .month, for: Date())!.start
            let previous = BillingController.calendar.date(byAdding: .month, value: -1, to: current)!
            try await self.seedEstimatedUsage(app, org: org, at: previous.addingTimeInterval(600), bytes: 100_000_000_001)
            _ = try await JobScheduler.run(BillingUsageInvoiceJob(now: { current }), on: app.db, at: current)
            let rows = try await BillingUsageInvoice.query(on: app.db).all()
            let invoice = try XCTUnwrap(rows.first)
            let prepared = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake)
            let quote = try XCTUnwrap(prepared)
            try await app.test(.GET, "api/orgs/\(org)/billing/confirmations/\(try quote.requireID())", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertEqual(body["invoiceRevision"] as? Int, 1)
                XCTAssertEqual((body["usageTransferBytes"] as? NSNumber)?.int64Value, 100_000_000_001)
                let expected = String(ISO8601DateFormatter().string(from: previous.addingTimeInterval(600)).prefix(19))
                XCTAssertEqual((body["firstUsageAt"] as? String).map { String($0.prefix(19)) }, expected)
                XCTAssertEqual((body["lastUsageAt"] as? String).map { String($0.prefix(19)) }, expected)
            })
            let orders = await fake.orders
            XCTAssertTrue(orders.isEmpty)
        }
    }
}


extension TossBillingDBTests {
    func testPendingOldUsageDoesNotBlockNewSubscriptionConsent() async throws {
        for manual in [false, true] {
            for expired in [false, true] {
                try await withDB { app, org, fake in
                    let at = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
                    let initial = try await self.renewalSubscription(app, org: org, end: at.addingTimeInterval(7 * 86_400))
                    initial.billingKey = try fake.cipher.encrypt("synthetic-billing-fixture")
                    try await initial.update(on: app.db)
                    let invoice = try await self.unpaidUsageInvoice(app, org: org)
                    let invoiceID = try invoice.requireID()
                    await fake.setChargeFails(true)
                    if manual {
                        guard let quote = try await self.preparedInvoice(app, org: org, invoice: invoiceID, fake: fake) else { return }
                        try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                            Self.session(&req)
                            try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
                        }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
                    } else {
                        guard let job = try self.usageCollectionJob(app) else { return }
                        _ = try await JobScheduler.run(job, on: app.db, at: at)
                    }
                    let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
                    let old = try XCTUnwrap(attempts.first)
                    XCTAssertEqual(attempts.count, 1)
                    XCTAssertTrue(old.reconciliationPending)
                    try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                                       afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                    let deleted = await fake.deleted
                    XCTAssertEqual(deleted, ["synthetic-billing-fixture"])
                    let canceledRow = try await BillingController.subscription(org, on: app.db)
                    let canceled = try XCTUnwrap(canceledRow)
                    XCTAssertNil(canceled.billingKey)
                    if expired {
                        canceled.currentPeriodEnd = at.addingTimeInterval(-60)
                        canceled.currentPeriodStart = BillingController.calendar.date(byAdding: .month, value: -1, to: canceled.currentPeriodEnd)!
                        try await canceled.update(on: app.db)
                    }
                    await fake.setChargeFails(false)
                    await fake.setCardSummary("CARD •••• 1234")
                    let capture = ConfirmationCapture()
                    try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                        Self.session(&req)
                        try req.content.encode(BillingController.Authorization(authKey: "synthetic-new-subscription", customerKey: canceled.customerKey))
                    }, afterResponse: { res async throws in
                        XCTAssertEqual(res.status, .ok, "Old usage lookup must not block a new, separately approved subscription")
                        guard res.status == .ok else { return }
                        let body = try res.content.decode(ConfirmationRequest.self)
                        await capture.store(body.confirmationID)
                    })
                    guard let id = await capture.value(), let quote = try await BillingConfirmation.find(id, on: app.db) else { return }
                    let input = try BillingConfirmations.input(quote)
                    XCTAssertEqual(input.purpose, expired ? "start" : "resume")
                    XCTAssertEqual(input.amountWon, expired ? 9900 : 0)
                    try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                        Self.session(&req)
                        try req.content.encode(ConfirmationRequest(confirmationID: id))
                    }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                    let activeRow = try await BillingController.subscription(org, on: app.db)
                    let active = try XCTUnwrap(activeRow)
                    XCTAssertEqual(active.status, .active)
                    XCTAssertEqual(active.usageAuthorizationID, id)
                    let state = try BillingConfirmations.state(active)
                    let before = await fake.orders
                    XCTAssertEqual(before.count, expired ? 2 : 1)
                    let charged = await fake.chargedAmounts
                    XCTAssertEqual(charged[old.orderID], 100)
                    XCTAssertEqual(charged.values.sorted(), expired ? [100, 9900] : [100])
                    let unpaid = try await BillingUsageInvoice.find(invoiceID, on: app.db)
                    XCTAssertEqual(unpaid?.collectedWon, 0)
                    let stillPending = try await BillingPaymentAttempt.find(old.id, on: app.db)
                    XCTAssertEqual(stillPending?.reconciliationPending, true)
                    try await Self.usageReconcile(app, fake: fake, at: at.addingTimeInterval(86_401))
                    let after = await fake.orders
                    XCTAssertEqual(after, before, "Old requests may only be looked up, even if the provider reuses the same opaque key")
                    await fake.setLookupOverride(TossPayment(paymentKey: "synthetic-payment-fixture", orderId: old.orderID,
                        mId: "synthetic-merchant", currency: "KRW", type: "BILLING", method: "카드", totalAmount: 100,
                        balanceAmount: 100, status: "DONE"))
                    try await Self.usageReconcile(app, fake: fake, at: at.addingTimeInterval(86_522))
                    let paid = try await BillingUsageInvoice.find(invoiceID, on: app.db)
                    XCTAssertEqual(paid?.collectedWon, 100)
                    let unchangedRow = try await BillingController.subscription(org, on: app.db)
                    let unchanged = try XCTUnwrap(unchangedRow)
                    XCTAssertEqual(try BillingConfirmations.state(unchanged), state)
                    let orders = await fake.orders, refunds = await fake.refunds
                    XCTAssertEqual(orders, before)
                    XCTAssertTrue(refunds.isEmpty)
                }
            }
        }
    }
}


extension TossBillingDBTests {
    func testUnresolvedBaseOrFailedCleanupStillBlocksFreshConsent() async throws {
        for failedCleanup in [false, true] {
            try await withDB { app, org, fake in
                let at = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
                let end = at.addingTimeInterval(failedCleanup ? 86_400 : -60)
                let initial = try await self.renewalSubscription(app, org: org, end: end)
                if !failedCleanup {
                    await fake.setChargeFails(true)
                    try await self.renew(app, fake: fake, at: end)
                    let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
                    let pending = try XCTUnwrap(attempts.first)
                    XCTAssertEqual(attempts.count, 1)
                    XCTAssertTrue(pending.reconciliationPending)
                    XCTAssertNil(try BillingReconciliation.request(pending).invoiceID)
                }
                await fake.setDeleteFails(failedCleanup)
                try await app.test(.POST, "api/orgs/\(org)/billing/cancel", beforeRequest: Self.session,
                                   afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                try await app.test(.POST, "api/orgs/\(org)/billing/prepare", beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(BillingController.Authorization(authKey: "synthetic-blocked-consent", customerKey: initial.customerKey))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
                let issues = await fake.issues, orders = await fake.orders
                XCTAssertEqual(issues, 0)
                XCTAssertEqual(orders.count, failedCleanup ? 0 : 1)
                if failedCleanup {
                    let cleanups = try await BillingConfirmation.query(on: app.db).filter(\.$state == "cleanup").all()
                    XCTAssertEqual(cleanups.count, 1)
                    XCTAssertNotNil(cleanups.first?.billingKey)
                } else {
                    let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
                    XCTAssertEqual(attempts.count, 1)
                    XCTAssertEqual(attempts.first?.reconciliationPending, true)
                }
            }
        }
    }
}


extension TossBillingDBTests {
    func testAutomaticRenewalCannotAddAnOrderWhileExplicitBasePaymentIsUnresolved() async throws {
        try await withDB { app, org, fake in
            let at = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            let end = at.addingTimeInterval(-3600)
            _ = try await self.renewalSubscription(app, org: org, end: end)
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let input = try BillingConfirmations.input(quote)
            XCTAssertEqual(input.purpose, "start")
            await fake.setLoseResponse(true)
            try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(ConfirmationRequest(confirmationID: quote.requireID()))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
            let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
            let explicit = try XCTUnwrap(attempts.first)
            XCTAssertEqual(attempts.count, 1)
            XCTAssertTrue(explicit.reconciliationPending)
            await fake.setLookupOverride(TossPayment(paymentKey: "synthetic-payment-fixture", orderId: explicit.orderID,
                mId: "synthetic-merchant", currency: "KRW", type: "BILLING", method: "카드", totalAmount: 9900,
                balanceAmount: 0, status: "IN_PROGRESS"))
            try await Self.usageReconcile(app, fake: fake, at: at.addingTimeInterval(61))
            try await self.renew(app, fake: fake, at: at.addingTimeInterval(62))
            let before = await fake.orders, charged = await fake.chargedAmounts
            XCTAssertEqual(before, [explicit.orderID], "An unresolved base payment must exclude another automatic base order")
            XCTAssertEqual(charged.values.sorted(), [9900])
            let pending = try await BillingPaymentAttempt.query(on: app.db).all()
            XCTAssertEqual(pending.count, 1)
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.currentPeriodEnd, end)
            XCTAssertEqual(unchanged?.status, .pastDue)
            await fake.setLookupOverride(nil)
            try await Self.usageReconcile(app, fake: fake, at: at.addingTimeInterval(123))
            try await self.renew(app, fake: fake, at: at.addingTimeInterval(124))
            let after = await fake.orders, refunds = await fake.refunds
            XCTAssertEqual(after, [explicit.orderID])
            XCTAssertTrue(refunds.isEmpty)
            let active = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(active?.status, .active)
            let final = try XCTUnwrap(active)
            XCTAssertEqual(final.currentPeriodEnd.timeIntervalSince1970, input.end.timeIntervalSince1970, accuracy: 0.001)
        }
    }
}

extension TossBillingDBTests {
    func testCanonicalRejectionReleasesConfirmationWithoutChargingAgain() async throws {
        for status in ["ABORTED", "EXPIRED"] {
            for (usage, canceled) in [(false, false), (true, false), (false, true)] {
                try await withDB { app, org, fake in
                    let at = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
                    let end = at.addingTimeInterval(usage ? 86_400 : -60)
                    let initial = try await self.renewalSubscription(app, org: org, end: end, status: canceled ? .canceled : .active)
                    let quote: BillingConfirmation
                    if usage {
                        let invoice = try await self.unpaidUsageInvoice(app, org: org)
                        guard let prepared = try await self.preparedInvoice(app, org: org, invoice: invoice.requireID(), fake: fake) else { return }
                        quote = prepared
                    } else {
                        quote = try await self.preparedConfirmation(app, org: org, fake: fake)
                    }
                    let id = try quote.requireID()
                    await fake.setChargeFails(true)
                    try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                        Self.session(&req)
                        try req.content.encode(ConfirmationRequest(confirmationID: id))
                    }, afterResponse: { res async in XCTAssertEqual(res.status, .badGateway) })
                    let attempts = try await BillingPaymentAttempt.query(on: app.db).all()
                    let attempt = try XCTUnwrap(attempts.first)
                    XCTAssertEqual(attempts.count, 1)
                    await fake.setLookupOverride(TossPayment(paymentKey: "synthetic-rejected-payment", orderId: attempt.orderID,
                        mId: "synthetic-merchant", currency: "KRW", type: "BILLING", method: "카드", totalAmount: usage ? 100 : 9900,
                        balanceAmount: 0, status: status))
                    try await Self.usageReconcile(app, fake: fake, at: at.addingTimeInterval(61))
                    let rejected = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
                    XCTAssertEqual(rejected?.paymentStatus, "failed")
                    XCTAssertEqual(rejected?.reconciliationPending, false)
                    let confirmation = try await BillingConfirmation.find(id, on: app.db)
                    XCTAssertEqual(confirmation?.state, "cleanup", "A canonical rejection must release processing state")
                    let subscription = try await BillingController.subscription(org, on: app.db)
                    XCTAssertEqual(subscription?.currentPeriodEnd, end)
                    XCTAssertEqual(subscription?.status, canceled ? .canceled : usage ? .active : .pastDue)
                    if usage { XCTAssertEqual(subscription?.billingKey, initial.billingKey) }
                    else { XCTAssertNil(subscription?.billingKey, "Rejected consent cannot authorize another automatic order") }
                    let closed = try await BillingConfirmations.recoverCleanup(id: id, database: app.db, client: fake, at: at.addingTimeInterval(62))
                    XCTAssertTrue(closed)
                    try await app.test(.GET, "api/orgs/\(org)/billing/confirmations/\(id)", beforeRequest: Self.session,
                                       afterResponse: { res async in XCTAssertEqual(res.status, usage ? .ok : .conflict) })
                    try await app.test(.POST, "api/orgs/\(org)/billing/confirm", beforeRequest: { req in
                        Self.session(&req)
                        try req.content.encode(ConfirmationRequest(confirmationID: id))
                    }, afterResponse: { res async in XCTAssertEqual(res.status, usage ? .ok : .conflict) })
                    try await self.renew(app, fake: fake, at: at.addingTimeInterval(63))
                    let orders = await fake.orders
                    XCTAssertEqual(orders, [attempt.orderID])
                    if let invoiceID = try BillingConfirmations.input(quote).invoiceID {
                        let invoice = try await BillingUsageInvoice.find(invoiceID, on: app.db)
                        XCTAssertEqual(invoice?.collectedWon, 0)
                        XCTAssertEqual(invoice?.creditedWon, 0)
                    }
                    let cleanup = try await BillingConfirmation.query(on: app.db).filter(\.$state == "cleanup").all()
                    for row in cleanup {
                        let recovered = try await BillingConfirmations.recoverCleanup(id: row.requireID(), database: app.db,
                            client: fake, at: at.addingTimeInterval(65))
                        XCTAssertTrue(recovered)
                    }
                    let invoiceID = try BillingConfirmations.input(quote).invoiceID
                    let path = invoiceID.map { "api/orgs/\(org)/billing/invoices/\($0)/prepare" } ?? "api/orgs/\(org)/billing/prepare"
                    try await app.test(.POST, path, beforeRequest: { req in
                        Self.session(&req)
                        try req.content.encode(BillingController.Authorization(authKey: "synthetic-new-after-rejection", customerKey: initial.customerKey))
                    }, afterResponse: { res async throws in
                        XCTAssertEqual(res.status, .ok)
                        if res.status == .ok { XCTAssertNotEqual(try res.content.decode(ConfirmationRequest.self).confirmationID, id) }
                    })
                    let afterRegistration = await fake.orders
                    XCTAssertEqual(afterRegistration, [attempt.orderID], "A fresh registration still requires a new explicit confirmation")
                }
            }
        }
    }
}

extension TossBillingDBTests {
    private static func billingRecords(_ app: Application, org: UUID) async throws -> [String: String] {
        let sql = try XCTUnwrap(app.db as? any SQLDatabase)
        var records: [String: String] = [:]
        for table in ["organization_subscriptions", "billing_confirmations", "billing_payment_attempts",
                      "billing_usage_entries", "billing_usage_invoices", "usage_rollups"] {
            let row = try await sql.raw("""
                SELECT COALESCE(jsonb_agg(to_jsonb(item) ORDER BY item.id), '[]')::text AS records
                FROM \(ident: table) item WHERE organization_id = \(bind: org)
                """).first()
            records[table] = try XCTUnwrap(row).decode(column: "records", as: String.self)
        }
        return records
    }

    private func request(_ app: Application, _ method: HTTPMethod, _ path: String, body: [String: String] = [:], expect status: HTTPStatus,
                         caller: String = "owner", authenticate: (inout XCTHTTPRequest) -> Void = TossBillingDBTests.session) async throws {
        try await app.test(method, path, beforeRequest: { req in
            authenticate(&req)
            if method == .POST { try req.content.encode(body, as: .json) }
        }, afterResponse: { res async in XCTAssertEqual(res.status, status, "\(caller) \(method) \(path)") })
    }

    private func sendWebhook(_ app: Application, type: String, createdAt: String, data: [String: Any]) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["eventType": type, "createdAt": createdAt, "data": data])
        try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
            req.headers.add(name: "tosspayments-webhook-transmission-time", value: "2026-11-03T00:00:00Z")
            req.headers.add(name: "tosspayments-webhook-transmission-id", value: "synthetic-" + type + createdAt)
            req.headers.add(name: "tosspayments-webhook-signature", value: Self.signature(body))
            req.body.writeBytes(body)
        }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
    }

    func testRejectedCrossOrganizationRequestsPreserveBothOrganizationsPaymentsAndUsage() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let other = try Organization(name: "Other billing records", slug: "other-billing-records")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            try await Membership(userID: XCTUnwrap(quote.actorID), organizationID: otherID, role: .owner).create(on: app.db)
            let ownKey = try await self.customer(app, org: org), otherKey = try await self.customer(app, org: otherID)
            let now = Date()
            for id in [org, otherID] {
                let attempt = BillingPaymentAttempt()
                attempt.$organization.id = id
                attempt.orderID = "synthetic-cross-" + id.uuidString
                attempt.periodStart = now
                attempt.periodEnd = now.addingTimeInterval(86_400)
                attempt.completed = true
                attempt.paymentStatus = "paid"
                attempt.reconciliationPending = false
                try await attempt.create(on: app.db)
                try await self.seedEstimatedUsage(app, org: id, at: now, bytes: 1000)
                let rollup = UsageRollup()
                rollup.$organization.id = id
                rollup.period = BillingController.period(now)
                rollup.transferBytes = 1000
                rollup.storageBytes = 123
                rollup.computedAt = now
                try await rollup.create(on: app.db)
            }
            _ = try await self.unpaidUsageInvoice(app, org: org)
            let foreignInvoice = try await self.unpaidUsageInvoice(app, org: otherID).requireID()
            let before = try await [Self.billingRecords(app, org: org), Self.billingRecords(app, org: otherID)]
            for table in ["organization_subscriptions", "billing_payment_attempts", "billing_usage_entries", "billing_usage_invoices", "usage_rollups"] {
                XCTAssertTrue(before.allSatisfy { $0[table] != "[]" }, table)
            }
            let calls = await fake.callCounts

            let own = "api/orgs/\(org)/billing", foreign = "api/orgs/\(otherID)/billing"
            let confirmation = try quote.requireID().uuidString
            try await self.request(app, .POST, own + "/prepare", body: ["authKey": "synthetic-cross-auth", "customerKey": otherKey], expect: .forbidden)
            try await self.request(app, .POST, own + "/invoices/\(foreignInvoice)/prepare",
                                   body: ["authKey": "synthetic-cross-auth", "customerKey": ownKey], expect: .notFound)
            try await self.request(app, .GET, own + "/invoices/\(foreignInvoice)", expect: .notFound)
            try await self.request(app, .POST, foreign + "/confirm", body: ["confirmationID": confirmation], expect: .notFound)
            try await self.request(app, .GET, foreign + "/confirmations/" + confirmation, expect: .notFound)

            let after = try await [Self.billingRecords(app, org: org), Self.billingRecords(app, org: otherID)]
            XCTAssertEqual(after, before)
            let callsAfter = await fake.callCounts
            XCTAssertEqual(callsAfter, calls)
        }
    }

    func testNonOwnerTeamServiceAndOperatorCallersNeverReachTheProvider() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let invoice = try await self.unpaidUsageInvoice(app, org: org).requireID()
            let ownerID = try XCTUnwrap(quote.actorID), confirmation = try quote.requireID().uuidString
            let authorization = try ["authKey": "synthetic-denied-auth", "customerKey": BillingConfirmations.input(quote).customerKey]
            let requests: [(HTTPMethod, String, [String: String])] = [
                (.POST, "/customer-key", [:]), (.POST, "/authorize", authorization), (.POST, "/prepare", authorization),
                (.POST, "/confirm", ["confirmationID": confirmation]), (.GET, "/confirmations/" + confirmation, [:]),
                (.GET, "", [:]), (.GET, "/payments", [:]), (.GET, "/invoices", [:]), (.GET, "/invoices/\(invoice)", [:]),
                (.POST, "/invoices/\(invoice)/prepare", authorization), (.POST, "/cancel", [:]),
            ]
            let before = try await Self.billingRecords(app, org: org)
            let calls = await fake.callCounts
            func assertDenied(_ caller: String, _ status: HTTPStatus = .notFound,
                              authenticate: (inout XCTHTTPRequest) -> Void = TossBillingDBTests.session) async throws {
                for (method, path, body) in requests {
                    try await self.request(app, method, "api/orgs/\(org)/billing" + path, body: body, expect: status,
                                           caller: caller, authenticate: authenticate)
                }
                let after = try await Self.billingRecords(app, org: org)
                XCTAssertEqual(after, before, caller)
                let callsAfter = await fake.callCounts
                XCTAssertEqual(callsAfter, calls, caller)
            }

            let value = try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$user.$id == ownerID).first()
            let membership = try XCTUnwrap(value)
            for role: MembershipRole in [.admin, .member] {
                membership.role = role
                try await membership.update(on: app.db)
                try await assertDenied(role.rawValue)
            }
            let team = try Team(organizationID: org, name: "Billing")
            try await team.create(on: app.db)
            try await TeamMembership(organizationID: org, teamID: team.requireID(), membershipID: membership.requireID()).create(on: app.db)
            try await assertDenied("Team member")
            try await membership.delete(on: app.db)
            try await assertDenied("revoked owner")

            let account = try OperatorAccount(id: ownerID, email: "billing-operator@example.invalid", name: "Operator")
            account.state = .active
            account.emailVerifiedAt = Date()
            try await account.create(on: app.db)
            for role: OperatorRole in [.superadmin, .billing] {
                let grant = OperatorGrant()
                grant.$account.id = ownerID
                grant.role = role
                grant.createdAt = Date()
                try await grant.create(on: app.db)
            }
            try await assertDenied("operator without membership")

            // The session stub resolves any token to the restored owner, so only the credential type can be rejected below.
            try await Membership(userID: ownerID, organizationID: org, role: .owner).create(on: app.db)
            try await assertDenied("operator session", .unauthorized) { req in
                req.headers.cookie = HTTPCookies(dictionaryLiteral: ("swr_operator_session", .init(string: "synthetic-session")))
            }
            let service = try ServiceAccount(organizationID: org, name: "Billing automation", createdBy: ownerID)
            try await service.create(on: app.db)
            let material = Self.hasher().generateServiceCredential()
            try await ServiceAccountCredential(organizationID: org, serviceAccountID: service.requireID(), issuedBy: ownerID,
                tokenHash: material.hash, scopes: [.packageAdmin]).create(on: app.db)
            try await assertDenied("service account", .unauthorized) { req in
                req.headers.bearerAuthorization = .init(token: material.plaintext)
            }

            try await self.request(app, .POST, "api/orgs/\(org)/billing/confirm", body: ["confirmationID": confirmation], expect: .ok)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testConfirmationCannotBeSubmittedByAnotherOwnerOfTheSameOrganization() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            let confirmation = try quote.requireID().uuidString, path = "api/orgs/\(org)/billing"
            let user = User(email: "second-billing-owner@example.invalid", name: "Second owner")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            try await Membership(userID: userID, organizationID: org, role: .owner).create(on: app.db)
            let ownerSession = app.sessionStoreFactory
            let actor = AuthenticatedActor(userID: userID, email: user.email, name: user.name, memberships: [])
            app.sessionStoreFactory = { _ in Session(actor) }
            let before = try await Self.billingRecords(app, org: org)
            let calls = await fake.callCounts
            try await self.request(app, .GET, path, expect: .ok, caller: "second owner")
            try await self.request(app, .GET, path + "/confirmations/" + confirmation, expect: .notFound, caller: "second owner")
            try await self.request(app, .POST, path + "/confirm", body: ["confirmationID": confirmation], expect: .notFound, caller: "second owner")
            let after = try await Self.billingRecords(app, org: org)
            XCTAssertEqual(after, before)
            let callsAfter = await fake.callCounts
            XCTAssertEqual(callsAfter, calls)
            app.sessionStoreFactory = ownerSession
            try await self.request(app, .POST, path + "/confirm", body: ["confirmationID": confirmation], expect: .ok)
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 1)
        }
    }

    func testNewBillingKeySurvivesSuspensionAndLateDeletionOfThePreviousKey() async throws {
        try await withDB { app, org, fake in
            let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            let suspended = try await self.renewalSubscription(app, org: org, end: now.addingTimeInterval(-4 * 86_400), status: .pastDue)
            XCTAssertEqual(suspended.effectiveTier(), .free)
            let other = try Organization(name: "Unaffected billing key", slug: "unaffected-billing-key")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            let unaffected = try await self.renewalSubscription(app, org: otherID, end: now.addingTimeInterval(86_400))
            unaffected.billingKey = try fake.cipher.encrypt("synthetic-other-key")
            try await unaffected.update(on: app.db)
            let otherBefore = try await Self.billingRecords(app, org: otherID)

            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            try await self.request(app, .POST, "api/orgs/\(org)/billing/confirm", body: ["confirmationID": quote.requireID().uuidString], expect: .ok)
            let installed = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(installed?.status, .active)
            XCTAssertEqual(installed?.effectiveTier(), .pro)
            XCTAssertEqual(try fake.cipher.decrypt(XCTUnwrap(installed?.billingKey)), "synthetic-billing-fixture")
            let subscription = try await Self.billingRecords(app, org: org)["organization_subscriptions"]

            try await Self.runCleanup(app, at: Date().addingTimeInterval(61))
            let deleted = await fake.deleted
            XCTAssertEqual(deleted, ["synthetic-renewal-key"])
            try await self.sendWebhook(app, type: "BILLING_DELETED", createdAt: "2026-12-25T00:00:00.000000",
                                       data: ["billingKey": "synthetic-renewal-key", "reason": "synthetic deletion"])
            let events = try await BillingWebhookEvent.query(on: app.db).count()
            XCTAssertEqual(events, 1)
            let retained = try await Self.billingRecords(app, org: org)["organization_subscriptions"]
            XCTAssertEqual(retained, subscription)
            let otherAfter = try await Self.billingRecords(app, org: otherID)
            XCTAssertEqual(otherAfter, otherBefore)
        }
    }

    func testPaidReceiptGrantsProOnlyInItsEnvironmentAndToItsCustomer() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setLoseResponse(true)
            try await self.request(app, .POST, "api/orgs/\(org)/billing/confirm", body: ["confirmationID": quote.requireID().uuidString], expect: .badGateway)
            let orders = await fake.orders
            let order = try XCTUnwrap(orders.first)
            let before = try await Self.billingRecords(app, org: org)
            // Same order, merchant and credential: only the environment differs.
            let live = FakeToss(environment: "live")
            await live.setLookupOverride(TossPayment(paymentKey: "synthetic-live-payment", orderId: order, mId: "synthetic-merchant",
                currency: "KRW", type: "BILLING", method: "카드", totalAmount: 9900, balanceAmount: 9900, status: "DONE"))
            let at = Date().addingTimeInterval(121)
            try await Self.usageReconcile(app, fake: live, at: at)
            let liveCalls = await live.callCounts
            XCTAssertEqual(liveCalls, [0, 0, 0, 0, 0, 0])
            let after = try await Self.billingRecords(app, org: org)
            XCTAssertEqual(after, before)

            let value = try await BillingController.subscription(org, on: app.db)
            let subscription = try XCTUnwrap(value)
            subscription.customerKey = BillingController.newCustomerKey()
            try await subscription.update(on: app.db)
            // The scheduler runs a job once per interval.
            try await Self.usageReconcile(app, fake: fake, at: at.addingTimeInterval(61))
            let lookups = await fake.lookups
            XCTAssertEqual(lookups, [order])
            let unchanged = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(unchanged?.tier, .free)
            XCTAssertEqual(unchanged?.currentPeriodStart, subscription.currentPeriodStart)
            XCTAssertEqual(unchanged?.currentPeriodEnd, subscription.currentPeriodEnd)
        }
    }

    func testWebhookForAnotherOrganizationsOrderChangesOnlyThatOrganization() async throws {
        try await withDB { app, org, _ in
            _ = try await self.customer(app, org: org)
            let owners = try await Membership.query(on: app.db).filter(\.$organization.$id == org).all()
            let other = try Organization(name: "Webhook order owner", slug: "webhook-order-owner")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            try await Membership(userID: XCTUnwrap(owners.first).$user.id, organizationID: otherID, role: .owner).create(on: app.db)
            _ = try await self.customer(app, org: otherID)
            for id in [org, otherID] {
                let value = try await BillingController.subscription(id, on: app.db)
                let subscription = try XCTUnwrap(value)
                let attempt = BillingPaymentAttempt()
                attempt.$organization.id = id
                attempt.orderID = BillingController.orderID(org: id, start: subscription.currentPeriodStart)
                attempt.periodStart = subscription.currentPeriodStart
                attempt.periodEnd = subscription.currentPeriodEnd
                attempt.completed = false
                try await attempt.create(on: app.db)
            }
            let before = try await Self.billingRecords(app, org: org)
            let foreign = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == otherID).first()
            let order = try XCTUnwrap(foreign).orderID
            for (status, createdAt, balance, tier, state) in [
                ("DONE", "2026-12-25T00:00:00Z", 9900, PlanTier.pro, SubscriptionStatus.active),
                ("CANCELED", "2026-12-25T01:00:00Z", 0, .free, .canceled),
            ] {
                try await self.sendWebhook(app, type: "PAYMENT_STATUS_CHANGED", createdAt: createdAt,
                                           data: ["orderId": order, "status": status, "totalAmount": 9900, "balanceAmount": balance])
                let changed = try await BillingController.subscription(otherID, on: app.db)
                XCTAssertEqual(changed?.tier, tier)
                XCTAssertEqual(changed?.status, state)
                let after = try await Self.billingRecords(app, org: org)
                XCTAssertEqual(after, before, status)
            }
        }
    }

    func testPaymentLookupRunsAfterReservationCommitsWithoutHoldingLocks() async throws {
        try await withDB { app, org, fake in
            let quote = try await self.preparedConfirmation(app, org: org, fake: fake)
            await fake.setLoseResponse(true)
            try await self.request(app, .POST, "api/orgs/\(org)/billing/confirm", body: ["confirmationID": quote.requireID().uuidString], expect: .badGateway)
            await fake.setOnLookup {
                let reserved = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).first()
                XCTAssertNotNil(reserved?.leaseToken, "The lookup reservation must be committed")
                XCTAssertNotNil(reserved?.lastLookupAt, "The lookup reservation must be committed")
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    let row = try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext(\(bind: "billing:" + org.uuidString))) AS billing, pg_try_advisory_xact_lock(hashtext('job:billing-reconcile')) AS scheduler").first()
                    XCTAssertEqual(try row?.decode(column: "billing", as: Bool.self), true)
                    XCTAssertEqual(try row?.decode(column: "scheduler", as: Bool.self), true)
                    let unlocked = try await sql.raw("SELECT id FROM billing_payment_attempts WHERE organization_id = \(bind: org) FOR UPDATE SKIP LOCKED").all()
                    XCTAssertEqual(unlocked.count, 1, "Provider I/O must not hold the payment row lock")
                }
            }
            try await Self.reconcile(app)
            let orders = await fake.orders, lookups = await fake.lookups
            XCTAssertEqual(orders.count, 1)
            XCTAssertEqual(lookups, orders)
            let payment = try await BillingPaymentAttempt.query(on: app.db).filter(\.$organization.$id == org).first()
            XCTAssertEqual(payment?.completed, true)
        }
    }
}
