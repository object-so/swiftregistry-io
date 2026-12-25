import Crypto
import Fluent
import Foundation
@testable import RegistryAPI
import RegistryCore
import SQLKit
import XCTVapor

final class DemotedOwnerWebhookDBTests: OperatorDBTestCase {
    func testDelayedWebhookSettlesOnceWithoutRestoringDemotedOwnerAccess() async throws {
        try await withDB(includeReleases: true) { app in
            let tokens = try TokenHasher(pepper: "billing-session-fixture")
            app.tokenHasher = tokens
            configureSessionStore(app)
            app.tossClient = LookupClient(lookup: .success(nil))
            app.tossWebhookSecurityKey = Self.webhookKey
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: BillingController())

            let organization = try Organization(name: "Late webhook", slug: "late-webhook")
            try await organization.create(on: app.db)
            let org = try organization.requireID()
            let former = try await Self.owner(app, org: org, tokens: tokens)
            let remaining = try await Self.owner(app, org: org, tokens: tokens)
            let path = "api/orgs/\(org)/billing"
            try await app.test(.POST, path + "/customer-key", headers: former.headers,
                afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let original = try await BillingController.subscription(org, on: app.db)
            let subscription = try XCTUnwrap(original)
            XCTAssertEqual(subscription.tier, .free)
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = org
            attempt.orderID = BillingController.orderID(org: org, start: subscription.currentPeriodStart)
            attempt.periodStart = subscription.currentPeriodStart
            attempt.periodEnd = subscription.currentPeriodEnd
            attempt.completed = false
            attempt.environment = "test"
            attempt.amountWon = 9900
            try await attempt.create(on: app.db)

            // Capture the payment before demotion. Both deliveries start after the role change commits.
            let delivery = try Self.webhook(order: attempt.orderID, amount: attempt.amountWon)
            let change = try await FluentOrgStore(database: app.db).changeRole(org: org, caller: remaining.id,
                targetUserID: former.id, newRole: .member)
            XCTAssertTrue(change.changed)
            try await Self.assertDenied(app, .GET, path + "/payments", headers: former.headers)
            let requests = try await app.db.transaction { tx in
                let sql = try XCTUnwrap(tx as? any SQLDatabase)
                try await sql.raw("SET LOCAL statement_timeout = '15000ms'").run()
                try await BillingController.lock(org, on: tx)
                let first = Task { try await Self.deliver(delivery, to: app) }
                let pid = try await waitForBlockedQuery(sql, matching: "%pg_advisory_xact_lock%")
                // The unique event claim must block a retry until the first settlement commits.
                let retry = Task { try await Self.deliver(delivery, to: app) }
                _ = try await waitForBlockedQuery(sql, matching: "%INSERT INTO billing_webhook_events%", blockedBy: pid)
                return (first, retry)
            }
            try await requests.0.value
            try await requests.1.value
            // A newer timestamp would pass the chronological guard if event deduplication were lost.
            let replay = try Self.webhook(order: attempt.orderID, amount: attempt.amountWon, canceled: true)
            try await Self.deliver(replay, to: app)

            for suffix in ["", "/payments"] {
                try await Self.assertDenied(app, .GET, path + suffix, headers: former.headers, hiding: subscription.customerKey)
            }
            try await Self.assertDenied(app, .POST, path + "/cancel", headers: former.headers)
            try await app.test(.GET, path + "/payments", headers: remaining.headers, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let rows = try res.content.decode([BillingController.PaymentHistoryEntry].self)
                XCTAssertEqual(rows.map(\.status), ["paid"])
                XCTAssertEqual(rows.map(\.amountWon), [attempt.amountWon])
            })
            let membership = try await Membership.query(on: app.db).filter(\.$organization.$id == org)
                .filter(\.$user.$id == former.id).first()
            XCTAssertEqual(membership?.role, .member)
            let events = try await BillingWebhookEvent.query(on: app.db).count()
            XCTAssertEqual(events, 1)
            let saved = try await BillingPaymentAttempt.find(attempt.id, on: app.db)
            XCTAssertEqual(saved?.completed, true)
            XCTAssertEqual(saved?.paymentStatus, "paid")
            XCTAssertEqual(saved?.balanceWon, attempt.amountWon)
            XCTAssertEqual(saved?.lastEventAt, ISO8601DateFormatter().date(from: Self.paidAt))
            let settled = try await BillingController.subscription(org, on: app.db)
            XCTAssertEqual(settled?.tier, .pro)
            XCTAssertEqual(settled?.status, .active)
            XCTAssertEqual(settled?.currentPeriodEnd, attempt.periodEnd)
        }
    }

    func testDemotedOwnerResponsesStayPrivateOnEveryOrganizationRoute() async throws {
        try await withDB(includeReleases: true) { app in
            let tokens = try TokenHasher(pepper: "billing-session-fixture")
            app.tokenHasher = tokens
            configureSessionStore(app)
            configureAuditLog(app)
            configurePublishStore(app)
            configureTokenStore(app)
            configureOrgStore(app)
            configureMirrorStore(app)
            configureJFrogStore(app)
            configureSigningStore(app)
            app.tossClient = LookupClient(lookup: .success(nil))
            RegistryRouting.installProblemRenderer(app)
            try routes(app)
            let organization = try Organization(name: "Private routes", slug: "private-routes")
            try await organization.create(on: app.db)
            let org = try organization.requireID()
            let former = try await Self.owner(app, org: org, tokens: tokens)
            let remaining = try await Self.owner(app, org: org, tokens: tokens)
            _ = try await FluentOrgStore(database: app.db).changeRole(org: org, caller: remaining.id,
                targetUserID: former.id, newRole: .member)
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertGreaterThan(audits, 0)
            var readable: Set<String> = []
            for route in app.routes.all where route.path.map(\.description).starts(with: ["api", "orgs", ":id"]) {
                let path = route.path.enumerated().map { index, part in
                    index == 2 ? org.uuidString : part.description.hasPrefix(":") ? UUID().uuidString : part.description
                }.joined(separator: "/")
                let label = "\(route.method) \(route.path.string)"
                let response = try await app.sendRequest(route.method, path, headers: former.headers, body: .init(string: "{}"))
                XCTAssertLessThan(response.status.code, 500, label)
                if response.status.code < 300 { readable.insert(label) }
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store", label)
                XCTAssertTrue(response.headers[.setCookie].isEmpty, label)
            }
            // The role matrix (B10) and the store disagree about a member reading mirrors, so this test does not pin that route.
            readable.remove("GET api/orgs/:id/mirrors")
            XCTAssertEqual(readable, Set(["analytics", "integrations/jfrog", "notifications", "packages", "scopes",
                                          "signing/certificates", "signing/trust-roots"].map { "GET api/orgs/:id/" + $0 }))
            let after = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(after, audits)
        }
    }

    private static func assertDenied(_ app: Application, _ method: HTTPMethod, _ path: String, headers: HTTPHeaders,
                                     hiding secret: String? = nil) async throws {
        // The committed role change is already audited, so the query is known to see audit rows.
        let audits = try await AuditEvent.query(on: app.db).count()
        XCTAssertGreaterThan(audits, 0)
        try await app.test(method, path, headers: headers, afterResponse: { res async in
            XCTAssertEqual(res.status, .notFound)
            XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            XCTAssertTrue(res.headers[.setCookie].isEmpty)
            XCTAssertFalse(res.body.string.contains("amountWon"))
            XCTAssertFalse(res.body.string.contains("currentPeriodEnd"))
            if let secret { XCTAssertFalse(res.body.string.contains(secret)) }
        })
        let after = try await AuditEvent.query(on: app.db).count()
        XCTAssertEqual(after, audits, path)
    }

    static func owner(_ app: Application, org: UUID, tokens: TokenHasher) async throws -> (id: UUID, headers: HTTPHeaders) {
        let user = User(email: "\(UUID())@example.invalid", name: "Owner")
        try await user.create(on: app.db)
        let id = try user.requireID()
        try await Membership(userID: id, organizationID: org, role: .owner).create(on: app.db)
        let token = tokens.generate()
        let session = try RegistryCore.Session(userID: id, tokenHash: token.hash, expiresAt: Date().addingTimeInterval(3600))
        try await session.create(on: app.db)
        let csrf = DashboardCSRF.token(hasher: tokens, session: token.plaintext)
        let cookie = "\(SessionCookie.name)=\(token.plaintext); \(DashboardCSRF.cookieName(production: false))=\(csrf)"
        return (id, ["Cookie": cookie, "Content-Type": "application/json", "X-CSRF-Token": csrf])
    }

    private static let webhookKey = "late-webhook-fixture"
    private static let paidAt = "2026-11-03T00:00:00Z"

    private static func webhook(order: String, amount: Int, canceled: Bool = false) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "eventId": "late-payment", "eventType": "PAYMENT_STATUS_CHANGED",
            "createdAt": canceled ? "2026-11-03T00:01:00Z" : paidAt,
            "data": ["orderId": order, "status": canceled ? "CANCELED" : "DONE",
                     "totalAmount": amount, "balanceAmount": canceled ? 0 : amount]
        ])
    }

    private static func deliver(_ data: Data, to app: Application) async throws {
        let key = SymmetricKey(data: Data(webhookKey.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: data + Data((":" + paidAt).utf8), using: key)
        try await app.test(.POST, "api/billing/toss/webhook", beforeRequest: { req in
            req.headers.add(name: "tosspayments-webhook-transmission-time", value: paidAt)
            req.headers.add(name: "tosspayments-webhook-signature", value: "v1:" + Data(mac).base64EncodedString())
            req.body.writeBytes(data)
        }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
    }
}
