import Crypto
import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct BillingSnapshot: Content {
    let tier: PlanTier
    let status: SubscriptionStatus
    let currentPeriodStart: Date?
    let currentPeriodEnd: Date?
    let storageBytes: Int64
    let transferBytes: Int64
    let storageLimitBytes: Int64?
    let transferLimitBytes: Int64?
    let overageWon: Int
}

/// Prevent framework error logging from serializing a DB bind containing a billing key.
private struct BillingPrivacyGuard: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard request.application.tossClient != nil else { throw Abort(.serviceUnavailable) }
        do { return try await next.respond(to: request) }
        catch let error as Abort { throw error }
        catch let error as RegistryAbort { throw error }
        catch { throw Abort(.internalServerError, reason: "Billing unavailable") }
    }
}

struct BillingController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let billing = routes.grouped(BillingPrivacyGuard()).grouped(SessionGuard()).grouped("api", "orgs", ":id", "billing")
        billing.post("customer-key", use: customerKey)
        billing.post("authorize", use: authorize)
        billing.get(use: snapshot)
        billing.post("cancel", use: cancel)
        routes.grouped(BillingPrivacyGuard()).on(.POST, "api", "billing", "toss", "webhook", body: .collect(maxSize: "64kb"), use: webhook)
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
    static func period(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year!, parts.month!)
    }
    static func orderID(org: UUID, start: Date) -> String {
        "sr_" + org.uuidString.lowercased().replacingOccurrences(of: "-", with: "") + "_" + period(start)
    }
    static func newCustomerKey() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var random = SystemRandomNumberGenerator()
        return String((0..<32).map { _ in alphabet.randomElement(using: &random)! })
    }
    static func database(_ req: Request) throws -> any Database {
        // Construct the driver with a silent logger; logging(to:) only wraps Fluent's logger.
        // Disable query history/traces too: a billing key is an opaque persistence secret.
        let logger = Logger(label: "billing-persistence") { _ in SwiftLogNoOpLogHandler() }
        guard let db = req.application.databases.database(logger: logger, on: req.eventLoop, withTracing: false) else { throw Abort(.serviceUnavailable) }
        return db
    }
    static func lock(_ org: UUID, on db: any Database) async throws {
        guard let sql = db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
        try await sql.raw("SELECT pg_advisory_xact_lock(hashtext(\(bind: "billing:" + org.uuidString)))").run()
    }
    static func owner(_ req: Request, on db: any Database) async throws -> UUID {
        guard req.application.tossClient != nil else { throw Abort(.serviceUnavailable) }
        let actor = try OrgController.actor(req)
        let org = try OrgController.uuidParam(req, "id")
        // Authoritative role lookup inside the same transaction as the change.
        guard try await Membership.query(on: db).filter(\.$organization.$id == org)
            .filter(\.$user.$id == actor.userID).filter(\.$role == .owner).first() != nil else { throw Abort(.notFound) }
        return org
    }
    static func audit(_ req: Request, org: UUID, action: String, outcome: AuditOutcome = .success, on db: any Database) async throws {
        let actor = try OrgController.actor(req)
        let organization = try await Organization.find(org, on: db)
        let event = try AuditEvent(organizationID: org, organizationLabel: organization?.slug,
                                   actorID: actor.userID, actorLabel: actor.userID.uuidString,
                                   action: "billing." + action, subject: org.uuidString, outcome: outcome)
        try await event.create(on: db)
    }
    static func subscription(_ org: UUID, on db: any Database) async throws -> OrganizationSubscription? {
        try await OrganizationSubscription.query(on: db).filter(\.$organization.$id == org).first()
    }
    static func response<T: Content>(_ value: T) throws -> Response {
        let response = Response(status: .ok)
        try response.content.encode(value)
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return response
    }

    func customerKey(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        struct Customer: Content { let customerKey: String }
        let key = try await Self.database(req).transaction { db in
            let org = try await Self.owner(req, on: db)
            try await Self.lock(org, on: db)
            if let existing = try await Self.subscription(org, on: db) {
                try await Self.audit(req, org: org, action: "customer-key", on: db)
                return existing.customerKey
            }
            let now = Date()
            let subscription = OrganizationSubscription(organizationID: org, tier: .free,
                customerKey: Self.newCustomerKey(), currentPeriodStart: now,
                currentPeriodEnd: Self.calendar.date(byAdding: .month, value: 1, to: now)!)
            try await subscription.create(on: db)
            try await Self.audit(req, org: org, action: "customer-key", on: db)
            return subscription.customerKey
        }
        return try Self.response(Customer(customerKey: key))
    }

    struct Authorization: Content { let authKey: String; let customerKey: String }
    func authorize(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body: Authorization
        do { body = try req.content.decode(Authorization.self) }
        catch { throw Abort(.badRequest, reason: "Invalid billing authorization") }
        guard !body.authKey.isEmpty, body.authKey.utf8.count <= 4096 else { throw Abort(.badRequest) }
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        // Phase one persists a stable attempt and the issued key before making a charge.
        // A failed issue rolls back everything. An ambiguous charge retains the key/order for retry.
        let org = try await Self.database(req).transaction { db in
            let org = try await Self.owner(req, on: db)
            try await Self.lock(org, on: db)
            guard let subscription = try await Self.subscription(org, on: db), subscription.customerKey == body.customerKey else { throw Abort(.forbidden) }
            if subscription.tier == .pro, subscription.status == .active, subscription.currentPeriodEnd > Date() { return org }
            let order = Self.orderID(org: org, start: Date())
            if let previous = try await BillingPaymentAttempt.query(on: db).filter(\.$orderID == order).first(), previous.completed {
                throw Abort(.conflict, reason: "This billing period has already been paid")
            }
            if subscription.billingKey == nil {
                do { subscription.billingKey = try await client.issueBillingKey(authKey: body.authKey, customerKey: body.customerKey).billingKey }
                catch { throw Abort(.badGateway, reason: "Billing authorization unavailable") }
                try await subscription.update(on: db)
            }
            let existing = try await BillingPaymentAttempt.query(on: db).filter(\.$organization.$id == org)
                .filter(\.$completed == false).first()
            if existing == nil {
                let start = Date()
                let attempt = BillingPaymentAttempt()
                attempt.$organization.id = org
                attempt.orderID = Self.orderID(org: org, start: start)
                attempt.periodStart = start
                attempt.periodEnd = Self.calendar.date(byAdding: .month, value: 1, to: start)!
                attempt.completed = false
                // A previously canceled subscription cannot buy the same period twice.
                if try await BillingPaymentAttempt.query(on: db).filter(\.$orderID == attempt.orderID).first() == nil {
                    try await attempt.create(on: db)
                }
            }
            return org
        }
        let paid = try await Self.database(req).transaction { db -> Bool in
            try await Self.lock(org, on: db)
            _ = try await Self.owner(req, on: db)
            guard let subscription = try await Self.subscription(org, on: db), subscription.customerKey == body.customerKey else { throw Abort(.forbidden) }
            if subscription.tier == .pro, subscription.status == .active, subscription.currentPeriodEnd > Date() { return true }
            guard let key = subscription.billingKey,
                  let attempt = try await BillingPaymentAttempt.query(on: db).filter(\.$organization.$id == org)
                    .filter(\.$completed == false).first() else { throw Abort(.conflict) }
            do {
                _ = try await client.charge(billingKey: key, customerKey: subscription.customerKey, amount: 9900,
                                            orderId: attempt.orderID, orderName: "Swift Registry Pro")
            } catch {
                subscription.status = .pastDue
                try await subscription.update(on: db)
                try await Self.audit(req, org: org, action: "charge", outcome: .failure, on: db)
                return false
            }
            subscription.tier = .pro
            subscription.status = .active
            subscription.currentPeriodStart = attempt.periodStart
            subscription.currentPeriodEnd = attempt.periodEnd
            try await subscription.update(on: db)
            attempt.completed = true
            try await attempt.update(on: db)
            try await Self.audit(req, org: org, action: "authorize", on: db)
            return true
        }
        guard paid else { throw Abort(.badGateway, reason: "Billing payment unavailable") }
        return try await snapshot(req)
    }

    func snapshot(_ req: Request) async throws -> Response {
        let org = try await Self.owner(req, on: Self.database(req))
        let subscription = try await Self.subscription(org, on: Self.database(req))
        let tier = subscription.map { $0.status.effectiveTier($0.tier) } ?? .free
        let usage = try await UsageRollup.query(on: Self.database(req)).filter(\.$organization.$id == org)
            .filter(\.$period == Self.period(Date())).first()
        let limits = tier.limits
        try await Self.audit(req, org: org, action: "read", on: Self.database(req))
        return try Self.response(BillingSnapshot(tier: tier, status: subscription?.status ?? .active,
            currentPeriodStart: subscription?.currentPeriodStart, currentPeriodEnd: subscription?.currentPeriodEnd,
            storageBytes: usage?.storageBytes ?? 0, transferBytes: usage?.transferBytes ?? 0,
            storageLimitBytes: limits.storageBytes, transferLimitBytes: limits.transferBytes,
            overageWon: PlanTier.overageWon(transferBytes: usage?.transferBytes ?? 0, limits: limits)))
    }

    func cancel(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        try await Self.database(req).transaction { db in
            let org = try await Self.owner(req, on: db)
            try await Self.lock(org, on: db)
            if let subscription = try await Self.subscription(org, on: db) {
                subscription.status = .canceled
                subscription.billingKey = nil
                try await subscription.update(on: db)
            }
            try await Self.audit(req, org: org, action: "cancel", on: db)
        }
        return try await snapshot(req)
    }

    struct Webhook: Decodable {
        let eventId: String
        let eventType: String
        let data: Payment?
        struct Payment: Decodable { let orderId: String?; let status: String? }
        private enum CodingKeys: String, CodingKey { case eventId, eventType, data }
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            eventId = try container.decode(String.self, forKey: .eventId)
            eventType = try container.decode(String.self, forKey: .eventType)
            // Unknown event payloads need not have the payment data shape.
            data = try? container.decode(Payment.self, forKey: .data)
        }
    }
    func webhook(_ req: Request) async throws -> HTTPStatus {
        guard req.application.tossClient != nil, let key = req.application.tossWebhookSecurityKey else { throw Abort(.serviceUnavailable) }
        guard let buffer = req.body.data, buffer.readableBytes <= 65_536 else { throw Abort(.payloadTooLarge) }
        let bytes = Data(buffer.readableBytesView)
        guard Self.validSignature(body: bytes, time: req.headers.first(name: "tosspayments-webhook-transmission-time"),
                                  signatures: req.headers["tosspayments-webhook-signature"].joined(separator: ","), key: key) else { throw Abort(.unauthorized) }
        let event: Webhook
        do { event = try JSONDecoder().decode(Webhook.self, from: bytes) } catch { throw Abort(.badRequest) }
        guard !event.eventId.isEmpty, event.eventId.utf8.count <= 255 else { throw Abort(.badRequest) }
        try await Self.database(req).transaction { db in
            guard let sql = db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            let inserted = try await sql.raw("""
                INSERT INTO billing_webhook_events (id, event_id, received_at)
                VALUES (\(bind: UUID()), \(bind: event.eventId), \(bind: Date()))
                ON CONFLICT (event_id) DO NOTHING RETURNING id
                """).all()
            guard !inserted.isEmpty else { return }
            guard ["PAYMENT_STATUS_CHANGED", "BILLING_PAYMENT_STATUS_CHANGED"].contains(event.eventType),
                  let order = event.data?.orderId,
                  let attempt = try await BillingPaymentAttempt.query(on: db).filter(\.$orderID == order).first() else { return }
            let org = attempt.$organization.id
            try await Self.lock(org, on: db)
            guard let subscription = try await Self.subscription(org, on: db), subscription.status != .canceled else { return }
            // Delayed events from old periods must not overwrite a newer subscription.
            guard subscription.currentPeriodStart <= attempt.periodStart else { return }
            switch event.data?.status {
            case "DONE":
                subscription.status = .active
                subscription.tier = .pro
                subscription.currentPeriodStart = attempt.periodStart
                subscription.currentPeriodEnd = attempt.periodEnd
                attempt.completed = true
                try await attempt.update(on: db)
            case "ABORTED", "EXPIRED": subscription.status = .pastDue
            default: return
            }
            try await subscription.update(on: db)
        }
        return .ok
    }

    static func validSignature(body: Data, time: String?, signatures: String, key: String) -> Bool {
        guard let time, !time.isEmpty else { return false }
        var message = body
        message.append(contentsOf: (":" + time).utf8)
        let expected = Array(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data(key.utf8))))
        var matched = false
        for signature in signatures.split(separator: ",") {
            let value = signature.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.hasPrefix("v1:"), let decoded = Data(base64Encoded: String(value.dropFirst(3))), decoded.count == expected.count else { continue }
            var difference: UInt8 = 0
            for (a, b) in zip(decoded, expected) { difference |= a ^ b }
            matched = (difference == 0) || matched
        }
        return matched
    }
}
