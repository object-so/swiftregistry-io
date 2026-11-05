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
        billing.get("payments", use: payments)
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
                customerKey: Self.newCustomerKey(), environment: req.application.tossClient!.environment, currentPeriodStart: now,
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
        let db = try Self.database(req)
        let org = try await db.transaction { tx in try await Self.owner(req, on: tx) }
        let at = Date()
        let paid = try await BillingCharge.perform(org: org, database: db, client: client, at: at, renewal: false,
            prepare: { subscription, tx in
                _ = try await Self.owner(req, on: tx)
                guard subscription.environment == client.environment else { throw Abort(.conflict, reason: "billing.error.environment") }
                guard subscription.customerKey == body.customerKey else { throw Abort(.forbidden) }
                if subscription.tier == .pro, subscription.status == .active, subscription.currentPeriodEnd > at { return false }
                if subscription.status == .canceled, subscription.currentPeriodEnd > at {
                    do { subscription.billingKey = try client.cipher.encrypt(await client.issueBillingKey(authKey: body.authKey, customerKey: body.customerKey).billingKey) }
                    catch { throw Abort(.badGateway, reason: (error as? TossError)?.messageKey ?? "billing.error.unavailable") }
                    subscription.status = .active
                    try await subscription.update(on: tx)
                    try await Self.audit(req, org: org, action: "authorize", on: tx)
                    return false
                }
                let order = Self.orderID(org: org, start: at)
                if let previous = try await BillingPaymentAttempt.query(on: tx).filter(\.$orderID == order).first(), previous.completed {
                    throw Abort(.conflict, reason: "This billing period has already been paid")
                }
                if subscription.billingKey == nil {
                    do { subscription.billingKey = try client.cipher.encrypt(await client.issueBillingKey(authKey: body.authKey, customerKey: body.customerKey).billingKey) }
                    catch { throw Abort(.badGateway, reason: (error as? TossError)?.messageKey ?? "billing.error.unavailable") }
                    try await subscription.update(on: tx)
                }
                return true
            }, audit: { success, tx in
                _ = try await Self.owner(req, on: tx)
                try await Self.audit(req, org: org, action: success ? "authorize" : "charge",
                                     outcome: success ? .success : .failure, on: tx)
            })
        guard paid != false else { throw Abort(.badGateway, reason: "Billing payment unavailable") }
        return try await snapshot(req)
    }

    func snapshot(_ req: Request) async throws -> Response {
        let org = try await Self.owner(req, on: Self.database(req))
        let subscription = try await Self.subscription(org, on: Self.database(req))
        let tier = subscription.map { $0.effectiveTier() } ?? .free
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

    struct PaymentHistoryEntry: Content {
        let periodStart: Date
        let periodEnd: Date
        let amountWon: Int
        let status: String
    }

    func payments(_ req: Request) async throws -> Response {
        let db = try Self.database(req)
        let org = try await Self.owner(req, on: db)
        let attempts = try await BillingPaymentAttempt.query(on: db)
            .filter(\.$organization.$id == org).sort(\.$periodStart, .descending)
            .sort(\.$id, .descending).limit(24).all()
        return try Self.response(attempts.map {
            PaymentHistoryEntry(periodStart: $0.periodStart, periodEnd: $0.periodEnd,
                                amountWon: 9900, status: $0.paymentStatus)
        })
    }

    func cancel(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let encryptedKey: String? = try await Self.database(req).transaction { db in
            let org = try await Self.owner(req, on: db)
            try await Self.lock(org, on: db)
            var key: String?
            if let subscription = try await Self.subscription(org, on: db) {
                key = subscription.billingKey
                subscription.status = .canceled
                subscription.billingKey = nil
                try await subscription.update(on: db)
            }
            try await Self.audit(req, org: org, action: "cancel", on: db)
            return key
        }
        if let encryptedKey, let client = req.application.tossClient {
            do { try await client.deleteBillingKey(client.cipher.decrypt(encryptedKey)) }
            catch { req.logger.error("Billing key deletion failed after cancellation") }
        }
        return try await snapshot(req)
    }

    struct Webhook: Decodable {
        let eventId: String?
        let eventType: String
        let data: Payment?
        let createdAt: String?
        struct Payment: Decodable {
            let orderId: String?
            let status: String?
            let totalAmount: Int?
            let balanceAmount: Int?
        }
        private enum CodingKeys: String, CodingKey { case eventId, eventType, data, createdAt }
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
            eventId = try container.decodeIfPresent(String.self, forKey: .eventId)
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
        guard let eventID = event.eventId ?? req.headers.first(name: "tosspayments-webhook-transmission-id"),
              !eventID.isEmpty, eventID.utf8.count <= 255 else { throw Abort(.badRequest) }
        try await Self.database(req).transaction { db in
            guard let sql = db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            let inserted = try await sql.raw("""
                INSERT INTO billing_webhook_events (id, event_id, received_at)
                VALUES (\(bind: UUID()), \(bind: eventID), \(bind: Date()))
                ON CONFLICT (event_id) DO NOTHING RETURNING id
                """).all()
            guard !inserted.isEmpty,
                  ["PAYMENT_STATUS_CHANGED", "BILLING_PAYMENT_STATUS_CHANGED"].contains(event.eventType),
                  let order = event.data?.orderId,
                  let attempt = try await BillingPaymentAttempt.query(on: db).filter(\.$orderID == order).first() else { return }
            let org = attempt.$organization.id
            try await Self.lock(org, on: db)
            // Reload under the organization lock: another event may have committed while waiting.
            guard let attempt = try await BillingPaymentAttempt.query(on: db).filter(\.$orderID == order).first(),
                  let subscription = try await Self.subscription(org, on: db),
                  subscription.environment == req.application.tossClient?.environment,
                  subscription.currentPeriodStart <= attempt.periodStart,
                  event.data?.totalAmount == 9900,
                  let created = event.createdAt,
                  let at = Self.eventDate(created),
                  attempt.lastEventAt.map({ at > $0 }) ?? true else { return }
            switch event.data?.status {
            case "DONE":
                guard subscription.status != .canceled, !["canceled", "partial_canceled"].contains(attempt.paymentStatus) else { return }
                subscription.status = .active
                subscription.tier = .pro
                subscription.currentPeriodStart = attempt.periodStart
                subscription.currentPeriodEnd = attempt.periodEnd
                attempt.completed = true
                attempt.paymentStatus = "paid"
                attempt.balanceWon = 9900
            case "CANCELED", "PARTIAL_CANCELED":
                guard attempt.completed, let balance = event.data?.balanceAmount,
                      balance >= 0, balance < (attempt.balanceWon ?? 9900),
                      (event.data?.status == "CANCELED" ? balance == 0 : balance > 0) else { return }
                attempt.balanceWon = balance
                attempt.paymentStatus = balance == 0 ? "canceled" : "partial_canceled"
                subscription.status = .canceled
                if balance == 0 { subscription.tier = .free }
            case "ABORTED", "EXPIRED":
                guard !attempt.completed, subscription.status != .canceled else { return }
                subscription.status = .pastDue
                attempt.paymentStatus = "failed"
            default: return
            }
            attempt.lastEventAt = at
            try await attempt.update(on: db)
            try await subscription.update(on: db)
        }
        return .ok
    }

    static func eventDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value) { return date }
        // Toss timestamps without an offset are KST.
        return formatter.date(from: value + "+09:00") ?? ISO8601DateFormatter().date(from: value + "+09:00")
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
