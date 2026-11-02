import Crypto
import Fluent
import Foundation
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

final class TossBillingDBTests: XCTestCase {
    actor FakeToss: TossClient {
        var issueFails = false
        var chargeFails = false
        var orders: [String] = []
        var issues = 0
        func setIssueFails(_ value: Bool) { issueFails = value }
        func setChargeFails(_ value: Bool) { chargeFails = value }
        func issueBillingKey(authKey: String, customerKey: String) async throws -> (billingKey: String, cardSummary: String) {
            issues += 1
            if issueFails { throw TossError.unavailable }
            return ("synthetic-billing-fixture", "CARD")
        }
        func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> String {
            orders.append(orderId)
            if chargeFails { throw TossError.unavailable }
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
    static func signature(_ data: Data) -> String {
        var message = data
        message.append(contentsOf: ":2026-11-03T00:00:00Z".utf8)
        return "v1:" + Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data("synthetic-security-fixture".utf8)))).base64EncodedString()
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
                let body = try JSONSerialization.data(withJSONObject: ["eventId": "synthetic-event", "eventType": "PAYMENT_STATUS_CHANGED", "data": ["orderId": attempt.orderID, "status": status]])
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
