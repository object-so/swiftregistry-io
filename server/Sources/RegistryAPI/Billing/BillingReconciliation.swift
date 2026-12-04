import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

enum BillingReconciliation {
    // Cover an order lookup, automatic charge, cancellation and receipt reconciliation.
    static let paymentLeaseDuration: TimeInterval = 120

    struct Request: Codable, Sendable {
        let organizationID: UUID
        let orderID: String
        let amount: Int
        let orderName: String
        let customerKey: String
        let encryptedKey: String?
        let environment: String
        let credentialID: String
        let merchantID: String?
        let start: Date
        let end: Date
        let previousStart: Date
        let previousEnd: Date
        let renewal: Bool
        let actorID: UUID?
        let confirmationID: UUID?
        let invoiceID: UUID?
        let usageAuthorizationID: UUID?
        let startingCanceled: Bool?
        let createdAt: Date
        let replayAllowed: Bool
    }

    struct Dispatch: Sendable {
        let id: UUID
        let lease: UUID
        let request: Request
        let initial: Bool
    }

    static func request(_ row: BillingPaymentAttempt) throws -> Request {
        guard let json = row.requestJSON else { throw Abort(.conflict) }
        return try JSONDecoder().decode(Request.self, from: Data(json.utf8))
    }

    static func reserve(_ row: BillingPaymentAttempt, subscription: OrganizationSubscription, client: any TossClient,
                        confirmation: BillingCharge.Confirmation?, renewal: Bool, initial: Bool, at: Date,
                        invoice: BillingUsageInvoice? = nil, authorizationKey: String? = nil,
                        on db: any Database) async throws -> Dispatch? {
        guard row.reconciliationPending, row.leaseUntil.map({ $0 <= at }) ?? true else { return nil }
        guard authorizationKey == nil || (invoice != nil && confirmation != nil) else { throw Abort(.conflict) }
        if let invoice {
            guard invoice.organizationID == row.$organization.id, invoice.environment == client.environment,
                  invoice.amountWon == row.amountWon, invoice.periodStart == row.periodStart,
                  invoice.periodEnd == row.periodEnd else { throw Abort(.conflict) }
        }
        if row.requestJSON == nil {
            let value = Request(organizationID: row.$organization.id, orderID: row.orderID, amount: row.amountWon,
                orderName: invoice == nil ? "Swift Registry Pro" : "Swift Registry transfer overage", customerKey: subscription.customerKey,
                encryptedKey: authorizationKey ?? (initial ? subscription.billingKey : nil), environment: subscription.environment,
                credentialID: client.credentialID, merchantID: confirmation?.merchantID ?? subscription.merchantID,
                start: row.periodStart, end: row.periodEnd, previousStart: subscription.currentPeriodStart,
                previousEnd: subscription.currentPeriodEnd, renewal: renewal, actorID: confirmation?.actorID,
                confirmationID: confirmation?.id, invoiceID: invoice?.id, usageAuthorizationID: invoice?.usageAuthorizationID,
                startingCanceled: initial && confirmation != nil && invoice == nil && subscription.status == .canceled,
                createdAt: at, replayAllowed: initial)
            row.environment = subscription.environment
            row.requestJSON = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
        let frozen = try request(row)
        guard frozen.organizationID == row.$organization.id, frozen.orderID == row.orderID,
              frozen.amount == row.amountWon, frozen.environment == client.environment else { throw Abort(.conflict) }
        let lease = UUID()
        row.leaseToken = lease; row.leaseUntil = at.addingTimeInterval(paymentLeaseDuration)
        if !initial { row.lastLookupAt = at }
        try await row.update(on: db)
        return try Dispatch(id: row.requireID(), lease: lease, request: frozen, initial: initial)
    }

    static func valid(_ receipt: TossPayment, for request: Request, client: any TossClient) -> Bool {
        !receipt.paymentKey.isEmpty && !receipt.mId.isEmpty && receipt.orderId == request.orderID &&
            receipt.totalAmount == request.amount && receipt.balanceAmount >= 0 && receipt.balanceAmount <= request.amount &&
            receipt.currency == "KRW" && receipt.type == "BILLING" && receipt.method == "카드" &&
            (request.merchantID.map { $0 == receipt.mId } ?? (request.credentialID == client.credentialID)) &&
            ["READY", "IN_PROGRESS", "WAITING_FOR_DEPOSIT", "DONE", "CANCELED", "PARTIAL_CANCELED", "ABORTED", "EXPIRED"].contains(receipt.status) &&
            (receipt.status != "DONE" || receipt.balanceAmount == request.amount) &&
            (receipt.status != "CANCELED" || receipt.balanceAmount == 0) &&
            (receipt.status != "PARTIAL_CANCELED" || (receipt.balanceAmount > 0 && receipt.balanceAmount < request.amount))
    }

    static func confirmedCanceledStart(_ frozen: Request, subscription: OrganizationSubscription?, on db: any Database) async throws -> Bool {
        guard frozen.startingCanceled == true, !frozen.renewal, frozen.invoiceID == nil,
              let subscription, subscription.status == .canceled, subscription.environment == frozen.environment,
              subscription.customerKey == frozen.customerKey, let key = subscription.billingKey, key == frozen.encryptedKey,
              let id = frozen.confirmationID, let actor = frozen.actorID,
              let confirmation = try await BillingConfirmation.find(id, on: db),
              confirmation.organizationID == frozen.organizationID, confirmation.actorID == actor,
              confirmation.state == "processing", confirmation.billingKey == key else { return false }
        let value = try BillingConfirmations.input(confirmation)
        return value.purpose == "start" && value.environment == frozen.environment &&
            value.credentialID == frozen.credentialID && value.customerKey == frozen.customerKey && value.amountWon == frozen.amount
    }

    static func hasConfirmedCanceledStart(_ subscription: OrganizationSubscription, on db: any Database) async throws -> Bool {
        let rows = try await BillingPaymentAttempt.query(on: db).filter(\.$organization.$id == subscription.$organization.id)
            .filter(\.$environment == subscription.environment).filter(\.$reconciliationPending == true).filter(\.$requestJSON != nil).all()
        for row in rows {
            if try await confirmedCanceledStart(request(row), subscription: subscription, on: db) { return true }
        }
        return false
    }

    static func confirmedInvoicePayment(_ frozen: Request, on db: any Database) async throws -> Bool {
        guard let id = frozen.confirmationID, let invoiceID = frozen.invoiceID, let actor = frozen.actorID,
              let key = frozen.encryptedKey, let row = try await BillingConfirmation.find(id, on: db),
              row.organizationID == frozen.organizationID, row.actorID == actor, row.state == "processing",
              row.billingKey == key else { return false }
        let value = try BillingConfirmations.input(row)
        return value.purpose == "usage" && value.invoiceID == invoiceID && value.amountWon == frozen.amount &&
            value.environment == frozen.environment && value.credentialID == frozen.credentialID && value.customerKey == frozen.customerKey
    }

    static func canReplay(_ dispatch: Dispatch, database: any Database, client: any TossClient, at: Date) async throws -> Bool {
        let frozen = dispatch.request
        guard frozen.replayAllowed, frozen.credentialID == client.credentialID,
              frozen.environment == client.environment, frozen.encryptedKey != nil,
              at >= frozen.createdAt, at.timeIntervalSince(frozen.createdAt) < 15 * 86_400 else { return false }
        return try await database.transaction { tx in
            try await BillingController.lock(frozen.organizationID, on: tx)
            guard let row = try await BillingPaymentAttempt.find(dispatch.id, on: tx), row.leaseToken == dispatch.lease,
                  let subscription = try await BillingController.subscription(frozen.organizationID, on: tx),
                  subscription.environment == frozen.environment,
                  subscription.customerKey == frozen.customerKey else { return false }
            let manualInvoice = frozen.invoiceID != nil && frozen.confirmationID != nil
            if manualInvoice {
                guard try await confirmedInvoicePayment(frozen, on: tx) else { return false }
            } else {
                guard subscription.billingKey == frozen.encryptedKey else { return false }
                if subscription.status == .canceled {
                    guard try await confirmedCanceledStart(frozen, subscription: subscription, on: tx) else { return false }
                }
            }
            if let id = frozen.invoiceID {
                guard let invoice = try await BillingUsageInvoice.find(id, on: tx), invoice.organizationID == frozen.organizationID,
                      invoice.environment == frozen.environment, invoice.amountWon == frozen.amount,
                      invoice.collectedWon == 0, invoice.creditedWon == 0, manualInvoice || subscription.tier == .pro,
                      row.lastChargeAt.map({ at.timeIntervalSince($0) >= 86_400 }) ?? true else { return false }
                if !manualInvoice {
                    guard let authority = frozen.usageAuthorizationID, invoice.usageAuthorizationID == authority,
                          subscription.usageAuthorizationID == authority,
                          BillingUsageCollection.permitsAutomaticPayment(invoice, subscription: subscription) else { return false }
                }
            } else {
                guard subscription.currentPeriodStart == frozen.previousStart, subscription.currentPeriodEnd == frozen.previousEnd else { return false }
            }
            if let actor = frozen.actorID {
                do { _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: frozen.organizationID, caller: actor) }
                catch OrgStoreError.notFound { return false }
            }
            if frozen.renewal {
                guard at < frozen.start.addingTimeInterval(3 * 86_400),
                      row.lastChargeAt.map({ at.timeIntervalSince($0) >= 86_400 }) ?? true else { return false }
            }
            row.lastChargeAt = at
            try await row.update(on: tx)
            return true
        }
    }

    static func seal(_ receipt: TossPayment, dispatch: Dispatch, database: any Database, client: any TossClient) async throws {
        guard valid(receipt, for: dispatch.request, client: client) else { throw TossError.unavailable }
        let encrypted = try client.cipher.encrypt(String(decoding: JSONEncoder().encode(receipt), as: UTF8.self))
        try await database.transaction { tx in
            try await BillingController.lock(dispatch.request.organizationID, on: tx)
            guard let row = try await BillingPaymentAttempt.find(dispatch.id, on: tx), row.leaseToken == dispatch.lease else { throw Abort(.conflict) }
            row.providerReceipt = encrypted
            try await row.update(on: tx)
        }
    }

    static func release(_ dispatch: Dispatch, database: any Database, failed: Bool) async throws {
        try await database.transaction { tx in
            try await BillingController.lock(dispatch.request.organizationID, on: tx)
            guard let row = try await BillingPaymentAttempt.find(dispatch.id, on: tx), row.leaseToken == dispatch.lease else { return }
            row.leaseToken = nil; row.leaseUntil = nil
            try await row.update(on: tx)
            if failed, dispatch.request.invoiceID == nil, row.providerReceipt == nil,
               let subscription = try await BillingController.subscription(dispatch.request.organizationID, on: tx),
               subscription.status != .canceled, subscription.billingKey == dispatch.request.encryptedKey,
               subscription.currentPeriodStart == dispatch.request.previousStart,
               subscription.currentPeriodEnd == dispatch.request.previousEnd {
                subscription.status = .pastDue
                try await subscription.update(on: tx)
            }
        }
    }

    static func apply(_ receipt: TossPayment, dispatch: Dispatch, database: any Database, client: any TossClient,
                      audit: @escaping @Sendable (Bool, any Database) async throws -> Void) async throws -> Bool {
        let frozen = dispatch.request
        return try await database.transaction { tx in
            try await BillingController.lock(frozen.organizationID, on: tx)
            guard let row = try await BillingPaymentAttempt.find(dispatch.id, on: tx), row.leaseToken == dispatch.lease else { throw Abort(.conflict) }
            let subscription = try await BillingController.subscription(frozen.organizationID, on: tx)
            let paid = receipt.status == "DONE"
            let canceled = ["CANCELED", "PARTIAL_CANCELED"].contains(receipt.status)
            let rejected = ["ABORTED", "EXPIRED"].contains(receipt.status)
            let newStart = try await confirmedCanceledStart(frozen, subscription: subscription, on: tx)
            if frozen.invoiceID == nil, paid, subscription == nil || (subscription?.status == .canceled && !newStart) {
                row.paymentStatus = "paid"; row.balanceWon = receipt.balanceAmount
                try await row.update(on: tx)
                return false
            }
            guard paid || canceled || rejected else { return false }
            row.completed = paid || canceled
            row.paymentStatus = paid ? "paid" : canceled ? receipt.balanceAmount == 0 ? "canceled" : "partial_canceled" : "failed"
            row.balanceWon = receipt.balanceAmount
            row.reconciliationPending = false
            try await row.update(on: tx)
            if let id = frozen.invoiceID {
                guard let invoice = try await BillingUsageInvoice.find(id, on: tx),
                      invoice.organizationID == frozen.organizationID, invoice.environment == frozen.environment,
                      invoice.periodStart == frozen.start, invoice.periodEnd == frozen.end else { throw Abort(.conflict) }
                guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
                struct Totals: Decodable { let collected: Int; let credited: Int }
                let totals = try await sql.raw("""
                    SELECT COALESCE(SUM(balance_won), 0)::bigint AS collected,
                      COALESCE(SUM(amount_won - balance_won), 0)::bigint AS credited
                    FROM billing_payment_attempts
                    WHERE organization_id = \(bind: frozen.organizationID) AND environment = \(bind: frozen.environment)
                      AND request_json::jsonb->>'invoiceID' = \(bind: id.uuidString)
                      AND provider_receipt IS NOT NULL AND payment_status IN ('paid','canceled','partial_canceled')
                    """).first(decoding: Totals.self)
                guard let totals, totals.collected >= 0, totals.credited >= 0,
                      totals.collected <= invoice.amountWon, totals.credited <= invoice.amountWon - totals.collected else { throw Abort(.conflict) }
                invoice.collectedWon = totals.collected; invoice.creditedWon = totals.credited
                try await invoice.update(on: tx)
            } else if let subscription, subscription.environment == frozen.environment, subscription.customerKey == frozen.customerKey {
                if paid, subscription.tier != .enterprise,
                   subscription.currentPeriodStart <= frozen.start, subscription.currentPeriodEnd <= frozen.end,
                   subscription.billingKey == frozen.encryptedKey {
                    subscription.tier = .pro; subscription.status = .active
                    subscription.currentPeriodStart = frozen.start; subscription.currentPeriodEnd = frozen.end
                    subscription.merchantID = receipt.mId; subscription.credentialID = client.credentialID
                    try await subscription.update(on: tx)
                } else if canceled, subscription.currentPeriodStart <= frozen.start, subscription.currentPeriodEnd <= frozen.end {
                    _ = try await BillingConfirmations.detachKey(subscription, client: client, on: tx)
                    subscription.status = .canceled
                    if receipt.balanceAmount == 0 { subscription.tier = .free }
                    try await subscription.update(on: tx)
                } else if rejected, let id = frozen.confirmationID,
                          subscription.usageAuthorizationID == id, subscription.billingKey == frozen.encryptedKey {
                    _ = try await BillingConfirmations.detachKey(subscription, client: client, on: tx)
                    if subscription.status != .canceled { subscription.status = .pastDue }
                    try await subscription.update(on: tx)
                }
            }
            if let id = frozen.confirmationID, let confirmation = try await BillingConfirmation.find(id, on: tx),
               confirmation.state == "processing", row.completed || rejected {
                if frozen.invoiceID != nil || rejected { confirmation.state = "cleanup" }
                else { confirmation.state = "completed"; confirmation.billingKey = nil }
                try await confirmation.update(on: tx)
            }
            try await audit(frozen.invoiceID == nil ? paid : paid || canceled, tx)
            return paid || canceled
        }
    }

    static func execute(_ dispatch: Dispatch, database: any Database, client: any TossClient, at: Date,
                        audit: @escaping @Sendable (Bool, any Database) async throws -> Void) async throws -> Bool {
        let frozen = dispatch.request
        do {
            var payment: TossPayment?
            if !dispatch.initial { payment = try await client.payment(orderId: frozen.orderID) }
            if payment == nil {
                guard try await canReplay(dispatch, database: database, client: client, at: at), let key = frozen.encryptedKey else {
                    try await release(dispatch, database: database, failed: false)
                    return false
                }
                payment = try await client.charge(billingKey: client.cipher.decrypt(key), customerKey: frozen.customerKey,
                    amount: frozen.amount, orderId: frozen.orderID, orderName: frozen.orderName)
            }
            guard var receipt = payment, valid(receipt, for: frozen, client: client) else { throw TossError.unavailable }
            try await seal(receipt, dispatch: dispatch, database: database, client: client)
            if frozen.invoiceID == nil, !dispatch.initial, receipt.status == "DONE" {
                let subscription = try await BillingController.subscription(frozen.organizationID, on: database)
                let newStart = try await confirmedCanceledStart(frozen, subscription: subscription, on: database)
                if subscription == nil || (subscription?.status == .canceled && !newStart) {
                    receipt = try await client.cancelPayment(paymentKey: receipt.paymentKey, orderId: frozen.orderID)
                    guard valid(receipt, for: frozen, client: client), receipt.status == "CANCELED" else { throw TossError.unavailable }
                    try await seal(receipt, dispatch: dispatch, database: database, client: client)
                }
            }
            let applied = try await apply(receipt, dispatch: dispatch, database: database, client: client, audit: audit)
            try await release(dispatch, database: database, failed: false)
            return applied
        } catch {
            try? await release(dispatch, database: database, failed: true)
            if error is TossError || error is BillingKeyCipher.Failure {
                try await database.transaction { tx in
                    try await BillingController.lock(frozen.organizationID, on: tx)
                    try await audit(false, tx)
                }
            }
            throw error
        }
    }
}

private actor ReconciliationSelection {
    var ids: [UUID] = []
    func set(_ value: [UUID]) { ids = value }
    func get() -> [UUID] { ids }
}

struct BillingReconciliationJob: ScheduledJob {
    let name = "billing-reconcile"
    let interval: TimeInterval = 60
    let database: any Database
    let client: any TossClient
    let logger: Logger
    var now: @Sendable () -> Date = { Date() }
    private let selection = ReconciliationSelection()

    init(database: any Database, client: any TossClient, logger: Logger) {
        self.database = database; self.client = client; self.logger = logger
    }

    func run(_ tx: any Database) async throws {
        guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        struct Candidate: Decodable { let id: UUID }
        let at = now()
        let rows = try await sql.raw("""
            SELECT id FROM billing_payment_attempts
            WHERE reconciliation_pending = true AND environment = \(bind: client.environment)
              AND (lease_until IS NULL OR lease_until <= \(bind: at))
              AND (last_lookup_at IS NULL OR last_lookup_at <= \(bind: at.addingTimeInterval(-60)))
            ORDER BY last_lookup_at NULLS FIRST, id LIMIT 100
            """).all(decoding: Candidate.self)
        await selection.set(rows.map(\.id))
    }

    func afterRun() async throws {
        var resolved = 0, pending = 0
        for id in await selection.get() {
            do {
                let at = now()
                let dispatch = try await database.transaction { tx -> BillingReconciliation.Dispatch? in
                    guard let selected = try await BillingPaymentAttempt.find(id, on: tx) else { return nil }
                    try await BillingController.lock(selected.$organization.id, on: tx)
                    guard let row = try await BillingPaymentAttempt.find(id, on: tx), row.reconciliationPending,
                          row.leaseUntil.map({ $0 <= at }) ?? true else { return nil }
                    if row.requestJSON == nil {
                        guard let subscription = try await BillingController.subscription(row.$organization.id, on: tx) else { return nil }
                        return try await BillingReconciliation.reserve(row, subscription: subscription, client: client,
                            confirmation: nil, renewal: true, initial: false, at: at, on: tx)
                    }
                    let frozen = try BillingReconciliation.request(row)
                    guard frozen.environment == client.environment else { return nil }
                    let lease = UUID()
                    row.leaseToken = lease; row.leaseUntil = at.addingTimeInterval(BillingReconciliation.paymentLeaseDuration); row.lastLookupAt = at
                    try await row.update(on: tx)
                    return BillingReconciliation.Dispatch(id: id, lease: lease, request: frozen, initial: false)
                }
                guard let dispatch else { continue }
                let applied = try await BillingReconciliation.execute(dispatch, database: database, client: client, at: at,
                    audit: { success, tx in
                        let organization = try await Organization.find(dispatch.request.organizationID, on: tx)
                        let event = try AuditEvent(organizationID: organization?.id, organizationLabel: organization?.slug,
                            actorLabel: "billing-reconcile", action: "billing.reconcile", subject: dispatch.request.orderID,
                            outcome: success ? .success : .failure)
                        try await event.create(on: tx)
                    })
                if applied { resolved += 1 } else { pending += 1 }
            } catch is CancellationError { throw CancellationError() }
            catch { pending += 1 }
        }
        logger.notice("Billing reconciliation completed", metadata: ["resolved": "\(resolved)", "pending": "\(pending)"])
    }
}
