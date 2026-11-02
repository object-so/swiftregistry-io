import FluentKit
import Foundation
import SQLKit

public struct UsageRollupJob: ScheduledJob {
    public let name = "usage-rollup"
    public let interval: TimeInterval = 3600
    private let now: @Sendable () -> Date

    public init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    public func run(_ db: any Database) async throws {
        guard let sql = db as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let timestamp = now()
        let current = calendar.dateInterval(of: .month, for: timestamp)!.start
        let previous = calendar.date(byAdding: .month, value: -1, to: current)!
        let organizations = try await Organization.query(on: db).all()
        for start in [previous, current] {
            let end = calendar.date(byAdding: .month, value: 1, to: start)!
            let parts = calendar.dateComponents([.year, .month], from: start)
            let period = String(format: "%04d-%02d", parts.year!, parts.month!)
            for organization in organizations {
                let org = try organization.requireID()
                // 저장량은 집계 시점의 보유량이며 전송량만 UTC 월 구간으로 자른다.
                try await sql.raw("""
                    INSERT INTO usage_rollups (id, organization_id, period, transfer_bytes, storage_bytes, computed_at)
                    SELECT \(bind: UUID()), \(bind: org), \(bind: period),
                        (SELECT COALESCE(SUM(bytes), 0)::bigint FROM transfer_records
                         WHERE organization_id = \(bind: org) AND bucket_start >= \(bind: start) AND bucket_start < \(bind: end)),
                        (SELECT COALESCE(SUM(a.byte_size), 0)::bigint FROM artifacts a
                         JOIN releases r ON r.id = a.release_id JOIN packages p ON p.id = r.package_id
                         JOIN scopes s ON s.id = p.scope_id WHERE s.organization_id = \(bind: org)),
                        \(bind: timestamp)
                    ON CONFLICT (organization_id, period) DO UPDATE SET
                        transfer_bytes = EXCLUDED.transfer_bytes, storage_bytes = EXCLUDED.storage_bytes,
                        computed_at = EXCLUDED.computed_at
                    """).run()
                try await sql.raw("""
                    INSERT INTO job_runs (id, job, period_key, completed_at)
                    VALUES (\(bind: UUID()), \(bind: name), \(bind: "\(org.uuidString.lowercased()):\(period)"), \(bind: timestamp))
                    ON CONFLICT (job, period_key) DO UPDATE SET completed_at = EXCLUDED.completed_at
                    """).run()
            }
        }
    }
}
