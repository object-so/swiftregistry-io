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
    let actualTransferBillingSince: Date?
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
        billing.post("authorize", use: legacyAuthorize)
        billing.post("prepare", use: authorize)
        billing.post("confirm", use: confirm)
        billing.get("confirmations", ":confirmationID", use: confirmationStatus)
        billing.get(use: snapshot)
        billing.get("payments", use: payments)
        billing.get("invoices", use: invoices)
        billing.get("invoices", ":invoiceID", use: invoice)
        billing.post("invoices", ":invoiceID", "prepare", use: prepareInvoice)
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
        // Fast precheck; business operations use BillingConfirmations.owner for locked revalidation.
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
            let org = try await BillingConfirmations.owner(req, on: db)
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
    func legacyAuthorize(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        _ = try await Self.owner(req, on: Self.database(req))
        throw Abort(.conflict, reason: "billing.error.confirmationRequired")
    }
    func authorize(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body: Authorization
        do { body = try req.content.decode(Authorization.self) }
        catch { throw Abort(.badRequest, reason: "Invalid billing authorization") }
        guard !body.authKey.isEmpty, body.authKey.utf8.count <= 4096,
              (22...50).contains(body.customerKey.utf8.count) else { throw Abort(.badRequest) }
        return try await BillingConfirmations.authorize(req, body: body)
    }

    func snapshot(_ req: Request) async throws -> Response {
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let now = Date(), month = Self.calendar.dateInterval(of: .month, for: now)!
        let snapshot = try await Self.database(req).transaction { db in
            let org = try await BillingConfirmations.owner(req, on: db)
            let subscription = try await Self.subscription(org, on: db)
            let tier = subscription.map { $0.effectiveTier(now: now) } ?? .free
            let usage = try await UsageRollup.query(on: db).filter(\.$organization.$id == org)
                .filter(\.$period == Self.period(now)).first()
            guard let sql = db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            struct BillableUsage: Decodable {
                let bytes: Int64
                let actualTransferBillingSince: Date?
            }
            guard let billable = try await sql.raw("""
                SELECT COALESCE(SUM(bytes), 0)::bigint AS bytes,
                       (SELECT effective_at FROM download_transfer_billing_cutover
                        WHERE effective_at <= \(bind: now)) AS "actualTransferBillingSince"
                FROM billing_usage_entries
                WHERE organization_id = \(bind: org) AND environment = \(bind: client.environment)
                  AND bucket_start >= \(bind: month.start) AND bucket_start < \(bind: month.end)
                """).first(decoding: BillableUsage.self) else { throw Abort(.serviceUnavailable) }
            let limits = tier.limits
            try await Self.audit(req, org: org, action: "read", on: db)
            return BillingSnapshot(tier: tier, status: subscription?.status ?? .active,
                currentPeriodStart: subscription?.currentPeriodStart, currentPeriodEnd: subscription?.currentPeriodEnd,
                storageBytes: usage?.storageBytes ?? 0, transferBytes: usage?.transferBytes ?? 0,
                storageLimitBytes: limits.storageBytes, transferLimitBytes: limits.transferBytes,
                overageWon: PlanTier.overageWon(transferBytes: billable.bytes, limits: PlanTier.pro.limits),
                actualTransferBillingSince: billable.actualTransferBillingSince)
        }
        return try Self.response(snapshot)
    }

    func confirm(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body: BillingConfirmations.Confirm
        do { body = try req.content.decode(BillingConfirmations.Confirm.self) }
        catch { throw Abort(.badRequest) }
        return try await BillingConfirmations.confirm(req, id: body.confirmationID)
    }

    func confirmationStatus(_ req: Request) async throws -> Response {
        let id = try OrgController.uuidParam(req, "confirmationID")
        return try await BillingConfirmations.status(req, id: id)
    }

    struct PaymentHistoryEntry: Content {
        let periodStart: Date
        let periodEnd: Date
        let amountWon: Int
        let status: String
    }

    func payments(_ req: Request) async throws -> Response {
        let entries = try await Self.database(req).transaction { db in
            let org = try await BillingConfirmations.owner(req, on: db)
            let attempts = try await BillingPaymentAttempt.query(on: db)
                .filter(\.$organization.$id == org).sort(\.$periodStart, .descending)
                .sort(\.$id, .descending).limit(24).all()
            return attempts.map {
                PaymentHistoryEntry(periodStart: $0.periodStart, periodEnd: $0.periodEnd,
                    amountWon: $0.amountWon, status: $0.paymentStatus)
            }
        }
        return try Self.response(entries)
    }

    func cancel(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let cleanupID: UUID? = try await Self.database(req).transaction { db in
            let org = try await BillingConfirmations.owner(req, on: db)
            let subscription = try await Self.subscription(org, on: db)
            try await BillingConfirmations.revokeDrafts(org: org, environment: subscription?.environment ?? client.environment, on: db)
            var cleanupID: UUID?
            if let subscription {
                cleanupID = try await BillingConfirmations.detachKey(subscription, client: client, on: db)
                subscription.status = .canceled
                try await subscription.update(on: db)
            }
            try await Self.audit(req, org: org, action: "cancel", on: db)
            return cleanupID
        }
        if let cleanupID {
            do {
                let closed = try await BillingConfirmations.recoverCleanup(id: cleanupID, database: Self.database(req), client: client, at: Date())
                if !closed { req.logger.error("Billing key cleanup remains pending after cancellation") }
            } catch { req.logger.error("Billing key cleanup remains pending after cancellation") }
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
    static func webhookIdentity(_ event: Webhook, environment: String, transmissionID: String?) throws -> String {
        if let id = event.eventId {
            guard !id.isEmpty, id.utf8.count <= 255 else { throw Abort(.badRequest) }
            return BillingConfirmations.hash(environment + ":event:" + id)
        }
        guard let transmissionID, !transmissionID.isEmpty, transmissionID.utf8.count <= 255 else { throw Abort(.badRequest) }
        // Delivery IDs change on retries; identify the logical payment transition instead.
        struct Transition: Encodable {
            let environment: String
            let eventType: String
            let createdAt: Date?
            let orderID: String?
            let status: String?
            let amount: Int?
            let balance: Int?
        }
        let value = Transition(environment: environment, eventType: event.eventType,
            createdAt: event.createdAt.flatMap(eventDate), orderID: event.data?.orderId,
            status: event.data?.status, amount: event.data?.totalAmount, balance: event.data?.balanceAmount)
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return BillingConfirmations.hash("transition:" + String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    func webhook(_ req: Request) async throws -> HTTPStatus {
        guard let client = req.application.tossClient, let key = req.application.tossWebhookSecurityKey else { throw Abort(.serviceUnavailable) }
        guard let buffer = req.body.data, buffer.readableBytes <= 65_536 else { throw Abort(.payloadTooLarge) }
        let bytes = Data(buffer.readableBytesView)
        guard Self.validSignature(body: bytes, time: req.headers.first(name: "tosspayments-webhook-transmission-time"),
                                  signatures: req.headers["tosspayments-webhook-signature"].joined(separator: ","), key: key) else { throw Abort(.unauthorized) }
        let event: Webhook
        do { event = try JSONDecoder().decode(Webhook.self, from: bytes) } catch { throw Abort(.badRequest) }
        let eventID = try Self.webhookIdentity(event, environment: client.environment,
            transmissionID: req.headers.first(name: "tosspayments-webhook-transmission-id"))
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
                  attempt.environment.map({ $0 == client.environment }) ?? true,
                  event.data?.totalAmount == attempt.amountWon,
                  let created = event.createdAt,
                  let at = Self.eventDate(created),
                  attempt.lastEventAt.map({ at > $0 }) ?? true else { return }
            if attempt.requestJSON != nil, try BillingReconciliation.request(attempt).invoiceID != nil {
                guard ["DONE", "CANCELED", "PARTIAL_CANCELED", "ABORTED", "EXPIRED"].contains(event.data?.status ?? "") else { return }
                attempt.lastEventAt = at; attempt.reconciliationPending = true
                try await attempt.update(on: db)
                return
            }
            guard let subscription = try await Self.subscription(org, on: db), subscription.environment == client.environment,
                  subscription.currentPeriodStart <= attempt.periodStart else { return }
            switch event.data?.status {
            case "DONE":
                guard subscription.status != .canceled, !["canceled", "partial_canceled"].contains(attempt.paymentStatus) else { return }
                subscription.status = .active
                subscription.tier = .pro
                subscription.currentPeriodStart = attempt.periodStart
                subscription.currentPeriodEnd = attempt.periodEnd
                attempt.completed = true
                attempt.paymentStatus = "paid"
                attempt.balanceWon = attempt.amountWon
            case "CANCELED", "PARTIAL_CANCELED":
                guard attempt.completed, let balance = event.data?.balanceAmount,
                      balance >= 0, balance < (attempt.balanceWon ?? attempt.amountWon),
                      (event.data?.status == "CANCELED" ? balance == 0 : balance > 0) else { return }
                attempt.balanceWon = balance
                attempt.paymentStatus = balance == 0 ? "canceled" : "partial_canceled"
                _ = try await BillingConfirmations.detachKey(subscription, client: client, on: db)
                subscription.status = .canceled
                if balance == 0 { subscription.tier = .free }
            case "ABORTED", "EXPIRED":
                guard !attempt.completed, subscription.status != .canceled else { return }
                subscription.status = .pastDue
                attempt.paymentStatus = "failed"
            default: return
            }
            attempt.lastEventAt = at
            attempt.environment = client.environment
            attempt.reconciliationPending = true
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
