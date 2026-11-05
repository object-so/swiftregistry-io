import Crypto
import Fluent
import Foundation
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

final class TossBillingDBTests: XCTestCase {
    actor FakeToss: TossClient {
        nonisolated let environment = "test"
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
        var issues = 0
        var failingCustomers: Set<String> = []
        var onCharge: (@Sendable () async throws -> Void)?
        func failCustomer(_ customer: String) { failingCustomers.insert(customer) }
        func setOnCharge(_ callback: @escaping @Sendable () async throws -> Void) { onCharge = callback }
        func setIssueFails(_ value: Bool) { issueFails = value }
        func setChargeFails(_ value: Bool) { chargeFails = value }
        func issueBillingKey(authKey: String, customerKey: String) async throws -> (billingKey: String, cardSummary: String) {
            issues += 1
            if issueFails { throw TossError.unavailable }
            return ("synthetic-billing-fixture", "CARD")
        }
        func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> String {
            orders.append(orderId)
            try await onCharge?()
            if chargeFails || failingCustomers.contains(customerKey) { throw TossError.unavailable }
            settledOrders.insert(orderId)
            return "synthetic-payment-fixture"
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
        try await ArtifactStorageClaimDBTests.withDB { app, package in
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
            let path = "api/orgs/\(org)/billing/authorize"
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
            let key = try await self.customer(app, org: org)
            let path = "api/orgs/\(org)/billing/authorize"
            await fake.setChargeFails(true)
            for failed in [true, false] {
                await fake.setChargeFails(failed)
                try await app.test(.POST, path, beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
                }, afterResponse: { res async in XCTAssertEqual(res.status, failed ? .badGateway : .ok) })
            }
            let orders = await fake.orders
            XCTAssertEqual(orders.count, 2)
            XCTAssertTrue(orders.first == orders.last)
            let issues = await fake.issues
            XCTAssertEqual(issues, 1)
            try await app.test(.GET, "api/orgs/\(org)/billing", beforeRequest: Self.session, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                let text = res.body.string
                XCTAssertFalse(text.contains("billingKey"))
                XCTAssertFalse(text.contains("billing_key"))
                XCTAssertFalse(text.contains("synthetic-billing-fixture"))
            })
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
            try await send(transmissionID: "synthetic-transmission")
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
        try await withDB { app, org, _ in
            let key = try await self.customer(app, org: org)
            let path = "api/orgs/\(org)/billing"
            try await app.test(.GET, path, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
            try await app.test(.POST, path + "/cancel", beforeRequest: { req in
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "synthetic-session")))
                req.headers.contentType = .json
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            try await app.test(.POST, path + "/authorize", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: key))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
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
            XCTAssertEqual(orders.count, 2)
            XCTAssertEqual(orders.first, before.first?.orderID)
            XCTAssertEqual(orders.last, before.first?.orderID)
            let settled = await fake.settledOrders
            XCTAssertEqual(settled.count, 1)
            let after = try await BillingPaymentAttempt.query(on: app.db).all()
            XCTAssertEqual(after.count, 1)
            XCTAssertEqual(after.first?.completed, true)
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
            try await app.test(.POST, "api/orgs/\(org)/billing/authorize", beforeRequest: { req in
                Self.session(&req)
                try req.content.encode(BillingController.Authorization(authKey: "synthetic-auth", customerKey: row.customerKey))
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
