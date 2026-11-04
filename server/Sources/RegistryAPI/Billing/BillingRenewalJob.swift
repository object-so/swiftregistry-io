import Fluent
import Foundation
import RegistryCore
import Vapor

/// Both entry points commit the durable identity before contacting the provider.
enum BillingCharge {
    struct Prepared: Sendable {
        let order: String
        let key: String
        let customer: String
        let start: Date
        let end: Date
        let oldStart: Date
        let oldEnd: Date
        let status: SubscriptionStatus
    }

    static func eligible(_ subscription: OrganizationSubscription, at: Date) -> Bool {
        subscription.tier == .pro && subscription.billingKey != nil && subscription.status != .canceled &&
            subscription.currentPeriodEnd <= at && at < subscription.currentPeriodEnd.addingTimeInterval(3 * 86_400)
    }

    /// nil means no charge was necessary; false means provider failure or a concurrent state change.
    static func perform(org: UUID, database: any Database, client: any TossClient, at: Date, renewal: Bool,
                        prepare: @escaping @Sendable (OrganizationSubscription, any Database) async throws -> Bool = { _, _ in true },
                        audit: @escaping @Sendable (Bool, any Database) async throws -> Void) async throws -> Bool? {
        let prepared: Prepared? = try await database.transaction { tx in
            try await BillingController.lock(org, on: tx)
            guard let subscription = try await BillingController.subscription(org, on: tx) else { throw Abort(.notFound) }
            guard subscription.environment == client.environment else {
                if renewal { return nil }
                throw Abort(.conflict, reason: "billing.error.environment")
            }
            if renewal, !eligible(subscription, at: at) { return nil }
            guard try await prepare(subscription, tx) else { return nil }
            guard let key = subscription.billingKey else { throw Abort(.conflict) }
            let start = renewal ? subscription.currentPeriodEnd : at
            let pending = BillingPaymentAttempt.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$completed == false)
            if renewal { pending.filter(\.$periodStart == start) }
            else { pending.filter(\.$periodStart <= at).filter(\.$periodEnd > at) }
            let existing = try await pending.sort(\.$periodStart).first()
            let attempt: BillingPaymentAttempt
            if let existing { attempt = existing }
            else {
                let order = BillingController.orderID(org: org, start: start)
                guard try await BillingPaymentAttempt.query(on: tx).filter(\.$orderID == order).first() == nil else {
                    throw Abort(.conflict, reason: "This billing period has already been paid")
                }
                attempt = BillingPaymentAttempt()
                attempt.$organization.id = org
                attempt.orderID = order
                attempt.periodStart = start
                attempt.periodEnd = BillingController.calendar.date(byAdding: .month, value: 1, to: start)!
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
            return Prepared(order: attempt.orderID, key: key, customer: subscription.customerKey,
                            start: attempt.periodStart, end: attempt.periodEnd,
                            oldStart: subscription.currentPeriodStart, oldEnd: subscription.currentPeriodEnd, status: subscription.status)
        }
        guard let prepared else { return nil }
        let succeeded: Bool
        let messageKey: String
        do {
            _ = try await client.charge(billingKey: try client.cipher.decrypt(prepared.key), customerKey: prepared.customer, amount: 9900,
                                        orderId: prepared.order, orderName: "Swift Registry Pro")
            succeeded = true
            messageKey = ""
        } catch is CancellationError { throw CancellationError() }
        catch { succeeded = false; messageKey = (error as? TossError)?.messageKey ?? "billing.error.unavailable" }
        let result = try await database.transaction { tx in
            try await BillingController.lock(org, on: tx)
            guard let subscription = try await BillingController.subscription(org, on: tx),
                  subscription.status == prepared.status, subscription.billingKey == prepared.key,
                  subscription.customerKey == prepared.customer,
                  subscription.currentPeriodStart == prepared.oldStart, subscription.currentPeriodEnd == prepared.oldEnd,
                  let attempt = try await BillingPaymentAttempt.query(on: tx).filter(\.$orderID == prepared.order).first(),
                  !attempt.completed else { return false }
            if succeeded {
                subscription.tier = .pro
                subscription.status = .active
                subscription.currentPeriodStart = prepared.start
                subscription.currentPeriodEnd = prepared.end
                attempt.completed = true
                attempt.paymentStatus = "paid"
                attempt.balanceWon = 9900
                try await attempt.update(on: tx)
            } else { subscription.status = .pastDue }
            try await subscription.update(on: tx)
            try await audit(succeeded, tx)
            return succeeded
        }
        if !renewal, !succeeded { throw Abort(.badGateway, reason: messageKey) }
        return result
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

func configuredBillingJobs(_ app: Application) throws -> [any ScheduledJob] {
    guard let client = app.tossClient else { return [] }
    let logger = Logger(label: "billing-persistence") { _ in SwiftLogNoOpLogHandler() }
    guard let database = app.databases.database(logger: logger, on: app.eventLoopGroup.next(), withTracing: false) else {
        throw Abort(.serviceUnavailable)
    }
    return [BillingRenewalJob(database: database, client: client, logger: app.logger)]
}
