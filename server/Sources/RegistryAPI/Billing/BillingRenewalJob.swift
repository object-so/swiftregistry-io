import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

/// Both entry points commit the durable identity before contacting the provider.
enum BillingCharge {
    struct Confirmation: Sendable {
        let id: UUID
        let start: Date
        let end: Date
        let actorID: UUID?
        let merchantID: String?
        var orderID: String { "sr_" + id.uuidString.lowercased().replacingOccurrences(of: "-", with: "") }
    }
    static func eligible(_ subscription: OrganizationSubscription, at: Date) -> Bool {
        subscription.tier == .pro && subscription.billingKey != nil && subscription.status != .canceled &&
            subscription.currentPeriodEnd <= at && at < subscription.currentPeriodEnd.addingTimeInterval(3 * 86_400)
    }

    /// nil means no charge was necessary; false means provider failure or a concurrent state change.
    static func perform(org: UUID, database: any Database, client: any TossClient, at: Date, renewal: Bool,
                        confirmation: Confirmation? = nil,
                        prepare: @escaping @Sendable (OrganizationSubscription, any Database) async throws -> Bool = { _, _ in true },
                        audit: @escaping @Sendable (Bool, any Database) async throws -> Void) async throws -> Bool? {
        let dispatch: BillingReconciliation.Dispatch? = try await database.transaction { tx in
            try await BillingController.lock(org, on: tx)
            guard let subscription = try await BillingController.subscription(org, on: tx) else { throw Abort(.notFound) }
            guard subscription.environment == client.environment else {
                if renewal { return nil }
                throw Abort(.conflict, reason: "billing.error.environment")
            }
            if renewal, !eligible(subscription, at: at) { return nil }
            guard try await prepare(subscription, tx) else { return nil }
            guard subscription.billingKey != nil else { throw Abort(.conflict) }
            let start = confirmation?.start ?? (renewal ? subscription.currentPeriodEnd : at)
            let pending = BillingPaymentAttempt.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$completed == false)
            if let confirmation { pending.filter(\.$orderID == confirmation.orderID) }
            else if renewal { pending.filter(\.$periodStart == start) }
            else { pending.filter(\.$periodStart <= at).filter(\.$periodEnd > at) }
            let existing = try await pending.sort(\.$periodStart).first()
            let order = existing?.orderID ?? confirmation?.orderID ?? BillingController.orderID(org: org, start: start)
            if confirmation != nil || renewal {
                // Different base orders must not overlap while the provider outcome is unknown.
                let inflight = try await BillingPaymentAttempt.query(on: tx).filter(\.$organization.$id == org)
                    .filter(\.$orderID != order).filter(\.$reconciliationPending == true)
                    .group(.or) { $0.filter(\.$environment == client.environment).filter(\.$environment == nil) }
                    .group(.or) { $0.filter(\.$requestJSON != nil).filter(\.$periodEnd > start) }.all()
                for attempt in inflight {
                    guard attempt.requestJSON != nil, try BillingReconciliation.request(attempt).invoiceID != nil else {
                        throw Abort(.conflict)
                    }
                }
            }
            let attempt: BillingPaymentAttempt
            let initial = existing == nil
            if let existing { attempt = existing }
            else {
                guard try await BillingPaymentAttempt.query(on: tx).filter(\.$orderID == order).first() == nil else {
                    throw Abort(.conflict, reason: "This billing period has already been paid")
                }
                attempt = BillingPaymentAttempt()
                attempt.$organization.id = org
                attempt.orderID = order
                attempt.periodStart = start
                attempt.periodEnd = confirmation?.end ?? BillingController.calendar.date(byAdding: .month, value: 1, to: start)!
                attempt.completed = false
                try await attempt.create(on: tx)
            }
            if renewal {
                // Durable per-order lease survives scheduler rollback, restarts and ambiguous responses.
                let prior = try await JobRun.query(on: tx).filter(\.$job == "billing-renewal-attempt")
                    .filter(\.$periodKey == attempt.orderID).first()
                if let prior, at.timeIntervalSince(prior.completedAt) < 86_400 { return nil }
                let record = prior ?? JobRun()
                record.job = "billing-renewal-attempt"
                record.periodKey = attempt.orderID
                record.completedAt = at
                try await record.save(on: tx)
            }
            // Freeze database-normalized dates, so retries compare the same persisted period.
            guard let persisted = try await BillingPaymentAttempt.find(attempt.id, on: tx) else { throw Abort(.conflict) }
            return try await BillingReconciliation.reserve(persisted, subscription: subscription, client: client,
                confirmation: confirmation, renewal: renewal, initial: initial, at: at, on: tx)
        }
        guard let dispatch else { return nil }
        do {
            return try await BillingReconciliation.execute(dispatch, database: database, client: client, at: at, audit: audit)
        } catch is CancellationError { throw CancellationError() }
        catch {
            if !renewal {
                if let provider = error as? TossError { throw Abort(.badGateway, reason: provider.messageKey) }
                throw error
            }
            return false
        }
    }
}

private actor RenewalSelection {
    var targets: [(UUID, Date)] = []
    func set(_ value: [(UUID, Date)]) { targets = value }
    func get() -> [(UUID, Date)] { targets }
}

struct BillingRenewalJob: ScheduledJob {
    let name = "billing-renewal"
    let interval: TimeInterval = 60
    let database: any Database
    let client: any TossClient
    let logger: Logger
    var now: @Sendable () -> Date = { Date() }
    private let selection = RenewalSelection()

    init(database: any Database, client: any TossClient, logger: Logger, now: @escaping @Sendable () -> Date = { Date() }) {
        self.database = database
        self.client = client
        self.logger = logger
        self.now = now
    }

    func run(_ tx: any Database) async throws {
        let at = now()
        let rows = try await OrganizationSubscription.query(on: tx)
            .filter(\.$environment == client.environment).filter(\.$currentPeriodEnd <= at).filter(\.$billingKey != nil).filter(\.$status != .canceled)
            .filter(\.$tier == .pro).filter(\.$currentPeriodEnd > at.addingTimeInterval(-3 * 86_400))
            .sort(\.$currentPeriodEnd).sort(\.$id).range(0..<100).all()
        await selection.set(rows.map { ($0.$organization.id, $0.currentPeriodEnd) })
    }

    func afterRun() async throws {
        let targets = await selection.get()
        let at = now()
        var succeeded = 0, failed = 0, processed = 0
        for (org, _) in targets {
            do {
                let paid = try await BillingCharge.perform(org: org, database: database, client: client, at: at, renewal: true,
                    audit: { success, tx in
                        let organization = try await Organization.find(org, on: tx)
                        let event = try AuditEvent(organizationID: org, organizationLabel: organization?.slug, actorLabel: "billing-renewal",
                            action: "billing.renewal", subject: org.uuidString, outcome: success ? .success : .failure)
                        try await event.create(on: tx)
                    })
                if let paid {
                    processed += 1
                    if paid { succeeded += 1 } else { failed += 1 }
                }
            } catch is CancellationError { throw CancellationError() }
            catch { processed += 1; failed += 1 }
        }
        logger.notice("Billing renewal completed", metadata: ["processed": "\(processed)", "succeeded": "\(succeeded)",
            "failed": "\(failed)", "oldest_overdue_period_end": "\(targets.first?.1.timeIntervalSince1970.description ?? "none")"])
    }
}

public func billingJobs(_ app: Application) throws -> [any ScheduledJob] {
    try configureBilling(app)
    return try configuredBillingJobs(app)
}

struct BillingCleanupJob: ScheduledJob {
    let name = "billing-cleanup"
    let interval: TimeInterval = 60
    let database: any Database
    let client: any TossClient
    let logger: Logger
    var now: @Sendable () -> Date = { Date() }
    private let selection = RenewalSelection()

    init(database: any Database, client: any TossClient, logger: Logger, now: @escaping @Sendable () -> Date = { Date() }) {
        self.database = database; self.client = client; self.logger = logger; self.now = now
    }

    func run(_ tx: any Database) async throws {
        guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        struct Candidate: Decodable { let id: UUID; let expires_at: Date }
        let at = now()
        let detached = try await OrganizationSubscription.query(on: tx).filter(\.$environment == client.environment)
            .filter(\.$status == .canceled).filter(\.$billingKey != nil).sort(\.$id).range(0..<100).all()
        for candidate in detached {
            try await BillingController.lock(candidate.$organization.id, on: tx)
            if let subscription = try await BillingController.subscription(candidate.$organization.id, on: tx),
               subscription.environment == client.environment, subscription.status == .canceled, subscription.billingKey != nil {
                if try await BillingReconciliation.hasConfirmedCanceledStart(subscription, on: tx) { continue }
                _ = try await BillingConfirmations.detachKey(subscription, client: client, on: tx, at: at)
                try await subscription.update(on: tx)
            }
        }
        let rows = try await sql.raw("""
            SELECT id, expires_at FROM billing_confirmations
            WHERE state IN ('issuing', 'ready', 'cleanup')
              AND input_json::jsonb->>'environment' = \(bind: client.environment)
              AND (state = 'cleanup' OR expires_at <= \(bind: at))
              AND (cleanup_attempted_at IS NULL OR cleanup_attempted_at <= \(bind: at.addingTimeInterval(-60)))
            ORDER BY cleanup_attempted_at NULLS FIRST, expires_at, id
            LIMIT 100
            """).all(decoding: Candidate.self)
        await selection.set(rows.map { ($0.id, $0.expires_at) })
    }

    func afterRun() async throws {
        let targets = await selection.get(), at = now()
        var closed = 0, pending = 0
        for (id, _) in targets {
            do {
                if try await BillingConfirmations.recoverCleanup(id: id, database: database, client: client, at: at) { closed += 1 }
                else { pending += 1 }
            } catch is CancellationError { throw CancellationError() }
            catch { pending += 1 }
        }
        logger.notice("Billing cleanup completed", metadata: ["closed": "\(closed)", "pending": "\(pending)"])
    }
}

func configuredBillingJobs(_ app: Application) throws -> [any ScheduledJob] {
    guard let client = app.tossClient else { return [] }
    let logger = Logger(label: "billing-persistence") { _ in SwiftLogNoOpLogHandler() }
    guard let database = app.databases.database(logger: logger, on: app.eventLoopGroup.next(), withTracing: false) else {
        throw Abort(.serviceUnavailable)
    }
    return [BillingUsageInvoiceJob(), BillingUsageCollectionJob(database: database, client: client, logger: app.logger),
            BillingReconciliationJob(database: database, client: client, logger: app.logger),
            BillingCleanupJob(database: database, client: client, logger: app.logger),
            BillingRenewalJob(database: database, client: client, logger: app.logger)]
}
