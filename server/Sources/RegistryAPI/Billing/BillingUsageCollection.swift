import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

enum BillingUsageCollection {
    static func orderID(_ invoice: UUID) -> String {
        "sr_usage_" + invoice.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    }

    static func permitsAutomaticPayment(_ invoice: BillingUsageInvoice, subscription: OrganizationSubscription?) -> Bool {
        guard let subscription, let authority = invoice.usageAuthorizationID else { return false }
        return subscription.environment == invoice.environment && subscription.tier == .pro &&
            subscription.status != .canceled && subscription.billingKey != nil && subscription.usageAuthorizationID == authority
    }

    static func prepare(_ id: UUID, database: any Database, client: any TossClient, at: Date) async throws -> BillingReconciliation.Dispatch? {
        try await database.transaction { tx in
            guard let selected = try await BillingUsageInvoice.find(id, on: tx) else { return nil }
            try await BillingController.lock(selected.organizationID, on: tx)
            guard let invoice = try await BillingUsageInvoice.find(id, on: tx), invoice.environment == client.environment,
                  invoice.amountWon > invoice.collectedWon + invoice.creditedWon,
                  let subscription = try await BillingController.subscription(invoice.organizationID, on: tx),
                  permitsAutomaticPayment(invoice, subscription: subscription) else { return nil }
            let reviewing = try await BillingInvoices.hasDraft(id, org: invoice.organizationID, on: tx, at: at)
            guard !reviewing else { return nil }
            let order = orderID(id)
            let existing = try await BillingPaymentAttempt.query(on: tx).filter(\.$orderID == order).first()
            let attempt: BillingPaymentAttempt
            if let existing { attempt = existing }
            else {
                guard invoice.collectedWon == 0, invoice.creditedWon == 0 else { return nil }
                attempt = BillingPaymentAttempt()
                attempt.$organization.id = invoice.organizationID; attempt.orderID = order
                attempt.periodStart = invoice.periodStart; attempt.periodEnd = invoice.periodEnd
                attempt.amountWon = invoice.amountWon; attempt.completed = false
                try await attempt.create(on: tx)
            }
            guard let persisted = try await BillingPaymentAttempt.find(attempt.id, on: tx) else { throw Abort(.conflict) }
            if persisted.requestJSON != nil {
                guard try BillingReconciliation.request(persisted).invoiceID == id else { throw Abort(.conflict) }
            }
            return try await BillingReconciliation.reserve(persisted, subscription: subscription, client: client,
                confirmation: nil, renewal: false, initial: existing == nil, at: at, invoice: invoice, on: tx)
        }
    }

    static func audit(_ id: UUID, org: UUID, success: Bool, on tx: any Database) async throws {
        let organization = try await Organization.find(org, on: tx)
        let event = try AuditEvent(organizationID: organization?.id, organizationLabel: organization?.slug,
            actorLabel: "billing-usage-collection", action: "billing.usage-collection", subject: id.uuidString,
            outcome: success ? .success : .failure)
        try await event.create(on: tx)
    }
}

private actor UsageCollectionSelection {
    var ids: [UUID] = []
    func set(_ value: [UUID]) { ids = value }
    func get() -> [UUID] { ids }
}

struct BillingUsageCollectionJob: ScheduledJob {
    let name = "billing-usage-collection"
    let interval: TimeInterval = 60
    let requiresCompleteDownloadLedger = true
    let database: any Database
    let client: any TossClient
    let logger: Logger
    let now: @Sendable () -> Date
    private let selection = UsageCollectionSelection()

    init(database: any Database, client: any TossClient, logger: Logger, now: @escaping @Sendable () -> Date = { Date() }) {
        self.database = database; self.client = client; self.logger = logger; self.now = now
    }

    func run(_ tx: any Database) async throws {
        guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        struct Candidate: Decodable { let id: UUID }
        let at = now()
        let rows = try await sql.raw("""
            SELECT i.id FROM billing_usage_invoices i
            JOIN organization_subscriptions s ON s.organization_id = i.organization_id
            LEFT JOIN billing_payment_attempts p ON p.order_id = 'sr_usage_' || replace(i.id::text, '-', '')
            WHERE i.environment = \(bind: client.environment) AND s.environment = i.environment
              AND s.tier = 'pro' AND s.status <> 'canceled' AND s.billing_key IS NOT NULL
              AND i.usage_authorization_id IS NOT NULL AND i.usage_authorization_id = s.usage_authorization_id
              AND i.amount_won > i.collected_won + i.credited_won
              AND (p.id IS NULL OR (p.reconciliation_pending = true
                AND (p.lease_until IS NULL OR p.lease_until <= \(bind: at))
                AND (p.last_lookup_at IS NULL OR p.last_lookup_at <= \(bind: at.addingTimeInterval(-60)))
                AND (p.last_charge_at IS NULL OR p.last_charge_at <= \(bind: at.addingTimeInterval(-86_400)))))
            ORDER BY p.last_lookup_at NULLS FIRST, i.issued_at, i.id LIMIT 100
            """).all(decoding: Candidate.self)
        await selection.set(rows.map(\.id))
    }

    func afterRun() async throws {
        var resolved = 0, pending = 0
        for id in await selection.get() {
            do {
                let at = now()
                guard let dispatch = try await BillingUsageCollection.prepare(id, database: database, client: client, at: at) else { continue }
                let applied = try await BillingReconciliation.execute(dispatch, database: database, client: client, at: at,
                    audit: { success, tx in
                        try await BillingUsageCollection.audit(id, org: dispatch.request.organizationID, success: success, on: tx)
                    })
                if applied { resolved += 1 } else { pending += 1 }
            } catch is CancellationError { throw CancellationError() }
            catch { pending += 1 }
        }
        logger.notice("Usage collection completed", metadata: ["resolved": "\(resolved)", "pending": "\(pending)"])
    }
}


enum BillingInvoiceSettlement {
    static func perform(_ req: Request, row: BillingConfirmation, database: any Database, client: any TossClient) async throws {
        let id = try row.requireID()
        let dispatch = try await database.transaction { tx -> BillingReconciliation.Dispatch? in
            let current = try await BillingConfirmations.confirmedRow(req, id: id, on: tx)
            if current.state != "ready" { return nil }
            guard let subscription = try await BillingController.subscription(current.organizationID, on: tx) else { throw Abort(.notFound) }
            let input = try await BillingConfirmations.validate(current, subscription: subscription, client: client, on: tx)
            guard let invoiceID = input.invoiceID, let key = current.billingKey else { throw Abort(.conflict) }
            let invoice = try await BillingInvoices.unpaid(invoiceID, org: current.organizationID, environment: client.environment, on: tx)
            let proof = BillingCharge.Confirmation(id: id, start: invoice.periodStart, end: invoice.periodEnd,
                actorID: current.actorID, merchantID: current.merchantID)
            guard try await BillingPaymentAttempt.query(on: tx).filter(\.$orderID == proof.orderID).first() == nil else { throw Abort(.conflict) }
            let attempt = BillingPaymentAttempt()
            attempt.$organization.id = current.organizationID; attempt.orderID = proof.orderID
            attempt.periodStart = invoice.periodStart; attempt.periodEnd = invoice.periodEnd
            attempt.amountWon = input.amountWon; attempt.completed = false
            try await attempt.create(on: tx)
            current.state = "processing"
            try await current.update(on: tx)
            guard let persisted = try await BillingPaymentAttempt.find(attempt.id, on: tx) else { throw Abort(.conflict) }
            return try await BillingReconciliation.reserve(persisted, subscription: subscription, client: client,
                confirmation: proof, renewal: false, initial: true, at: Date(), invoice: invoice, authorizationKey: key, on: tx)
        }
        guard let dispatch else { return }
        do {
            _ = try await BillingReconciliation.execute(dispatch, database: database, client: client, at: Date(),
                audit: { success, tx in
                    try await BillingController.audit(req, org: row.organizationID, action: "invoice-charge",
                        outcome: success ? .success : .failure, on: tx)
                })
        } catch is CancellationError { throw CancellationError() }
        catch {
            if let provider = error as? TossError { throw Abort(.badGateway, reason: provider.messageKey) }
            throw error
        }
    }
}
