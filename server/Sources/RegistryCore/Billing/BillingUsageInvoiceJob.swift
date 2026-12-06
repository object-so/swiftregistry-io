import FluentKit
import Foundation
import SQLKit

public struct BillingUsageInvoiceJob: ScheduledJob {
    public let name = "billing-usage-invoices"
    public let interval: TimeInterval = 3600
    public let requiresCompleteDownloadLedger = true
    private let now: @Sendable () -> Date
    public init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    public func run(_ db: any Database) async throws {
        guard let sql = db as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let at = now(), current = calendar.dateInterval(of: .month, for: at)!.start
        struct Candidate: Decodable {
            let organization_id: UUID
            let environment: String
            let period: String
        }
        let rows = try await sql.raw("""
            SELECT t.organization_id, t.environment,
              to_char(t.bucket_start AT TIME ZONE 'UTC', 'YYYY-MM') AS period
            FROM billing_usage_entries t
            WHERE t.bucket_start < \(bind: current)
              AND NOT EXISTS (SELECT 1 FROM billing_usage_invoice_entries m WHERE m.entry_id = t.id)
            GROUP BY t.organization_id, t.environment, period
            ORDER BY period, t.organization_id, t.environment LIMIT 100
            """).all(decoding: Candidate.self)
        // JobScheduler serializes issuers; immutable inputs do not need subscription locks.
        for candidate in rows {
            guard let start = ISO8601DateFormatter().date(from: candidate.period + "-01T00:00:00Z"),
                  let end = calendar.date(byAdding: .month, value: 1, to: start) else { throw BillingPersistenceError.sqlRequired }
            struct Authority: Decodable { let usage_authorization_id: UUID? }
            let authorities = try await sql.raw("""
                SELECT t.usage_authorization_id FROM billing_usage_entries t
                WHERE t.organization_id = \(bind: candidate.organization_id) AND t.environment = \(bind: candidate.environment)
                  AND t.bucket_start >= \(bind: start) AND t.bucket_start < \(bind: end)
                  AND NOT EXISTS (SELECT 1 FROM billing_usage_invoice_entries m WHERE m.entry_id = t.id)
                GROUP BY t.usage_authorization_id ORDER BY MIN(t.created_at), t.usage_authorization_id NULLS FIRST
                """).all(decoding: Authority.self)
            var prior = try await BillingUsageInvoice.query(on: db).filter(\.$organizationID == candidate.organization_id)
                .filter(\.$environment == candidate.environment).filter(\.$period == candidate.period)
                .sort(\.$revision, .descending).first()
            for authority in authorities {
                let id = UUID()
                struct Claimed: Decodable { let count: Int64; let bytes: Int64 }
                // The deferred FK makes source assignment and immutable invoice creation one atomic commit.
                guard let claimed = try await sql.raw("""
                    WITH claimed AS (
                      INSERT INTO billing_usage_invoice_entries (entry_id, invoice_id)
                      SELECT t.id, \(bind: id) FROM billing_usage_entries t
                      WHERE t.organization_id = \(bind: candidate.organization_id) AND t.environment = \(bind: candidate.environment)
                        AND t.bucket_start >= \(bind: start) AND t.bucket_start < \(bind: end)
                        AND t.usage_authorization_id IS NOT DISTINCT FROM \(bind: authority.usage_authorization_id)
                        AND NOT EXISTS (SELECT 1 FROM billing_usage_invoice_entries m WHERE m.entry_id = t.id)
                      ON CONFLICT (entry_id) DO NOTHING RETURNING entry_id
                    )
                    SELECT COUNT(*)::bigint AS count, COALESCE(SUM(t.bytes), 0)::bigint AS bytes
                    FROM claimed c JOIN billing_usage_entries t ON t.id = c.entry_id
                    """).first(decoding: Claimed.self) else { throw BillingPersistenceError.sqlRequired }
                if claimed.count == 0 { continue }
                let (bytes, bytesOverflow) = (prior?.transferBytes ?? 0).addingReportingOverflow(claimed.bytes)
                let (previous, priceOverflow) = (prior?.previousAmountWon ?? 0).addingReportingOverflow(prior?.amountWon ?? 0)
                guard !bytesOverflow, !priceOverflow else { throw BillingPersistenceError.sqlRequired }
                let total = PlanTier.overageWon(transferBytes: bytes, limits: PlanTier.pro.limits)
                guard total >= previous else { throw BillingPersistenceError.sqlRequired }
                let invoice = BillingUsageInvoice()
                invoice.id = id; invoice.organizationID = candidate.organization_id; invoice.environment = candidate.environment
                invoice.usageAuthorizationID = authority.usage_authorization_id
                invoice.period = candidate.period; invoice.revision = (prior?.revision ?? 0) + 1
                invoice.periodStart = start; invoice.periodEnd = end; invoice.transferBytes = bytes
                invoice.includedBytes = PlanTier.pro.limits.transferBytes!
                invoice.ratePerGBWon = PlanTier.pro.limits.overagePerGBWon!
                invoice.previousAmountWon = previous; invoice.amountWon = total - previous; invoice.issuedAt = at
                try await invoice.create(on: db)
                prior = invoice
            }
        }
    }
}
