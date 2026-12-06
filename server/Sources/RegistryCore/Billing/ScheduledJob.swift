import FluentKit
import Foundation
import SQLKit

public protocol ScheduledJob: Sendable {
    var name: String { get }
    var interval: TimeInterval { get }
    var requiresCompleteDownloadLedger: Bool { get }
    func run(_ db: any Database) async throws
    /// Runs only after the selection/work transaction has committed.
    func afterRun() async throws
}

public extension ScheduledJob {
    var requiresCompleteDownloadLedger: Bool { false }
    func afterRun() async throws {}
}

public enum JobScheduler {
    /// 잠금과 실행 키, 작업의 쓰기를 한 트랜잭션으로 묶는다.
    @discardableResult
    public static func run(_ job: any ScheduledJob, on database: any Database, at: Date = Date()) async throws -> Bool {
        precondition(job.interval.isFinite && job.interval > 0)
        let periodKey = "tick:\(Int64(floor(at.timeIntervalSince1970 / job.interval)))"
        if let leased = job as? any LeasedScheduledJob {
            return try await runLeased(leased, on: database, at: at, periodKey: periodKey)
        }
        let ran = try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            guard try await acquireLock(for: job.name, on: sql) else { return false }
            if try await JobRun.query(on: tx).filter(\.$job == job.name).filter(\.$periodKey == periodKey).first() != nil {
                return false
            }
            try await job.run(tx)
            let completed = JobRun()
            completed.job = job.name
            completed.periodKey = periodKey
            completed.completedAt = at
            try await completed.create(on: tx)
            return true
        }
        if ran { try await job.afterRun() }
        return ran
    }

    private static func acquireLock(for job: String, on sql: any SQLDatabase) async throws -> Bool {
        let row = try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext('job:' || \(bind: job))) AS acquired").first()
        return try row?.decode(column: "acquired", as: Bool.self) == true
    }

    private static func runLeased(
        _ job: any LeasedScheduledJob, on database: any Database, at: Date, periodKey: String
    ) async throws -> Bool {
        let owner = UUID()
        let id: UUID? = try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            guard try await acquireLock(for: job.name, on: sql) else { return nil }
            try await sql.raw("""
                DELETE FROM job_runs WHERE job = \(bind: job.name)
                  AND lease_expires_at <= clock_timestamp()
                """).run()
            let existing = try await JobRun.query(on: tx).filter(\.$job == job.name)
                .group(.or, { $0.filter(\.$periodKey == periodKey).filter(\.$leaseID != nil) }).first()
            guard existing == nil else { return nil }
            let claim = JobRun()
            claim.job = job.name
            claim.periodKey = periodKey
            claim.completedAt = at
            claim.leaseID = owner
            claim.leaseExpiresAt = try await sql.raw("SELECT clock_timestamp() + interval '5 minutes' AS expires")
                .first()?.decode(column: "expires", as: Date.self)
            guard claim.leaseExpiresAt != nil else { throw ScheduledJobLeaseError.expired }
            try await claim.create(on: tx)
            return try claim.requireID()
        }
        guard let id else { return false }
        let lease = ScheduledJobLease(database: database, id: id, owner: owner)
        do {
            try await job.runOutsideTransaction(lease)
            try await lease.transaction { tx in
                try await JobRun.query(on: tx).filter(\.$id == id)
                    .set(\.$leaseID, to: nil).set(\.$leaseExpiresAt, to: nil)
                    .set(\.$completedAt, to: Date()).update()
            }
        } catch {
            try? await JobRun.query(on: database).filter(\.$id == id).filter(\.$leaseID == owner).delete()
            throw error
        }
        return true
    }
}

public protocol LeasedScheduledJob: ScheduledJob {
    func runOutsideTransaction(_ lease: ScheduledJobLease) async throws
}

public extension LeasedScheduledJob {
    func run(_ db: any Database) async throws {}
}

enum ScheduledJobLeaseError: Error { case expired }

public struct ScheduledJobLease: Sendable {
    public let database: any Database
    let id: UUID
    let owner: UUID

    public func transaction<T: Sendable>(_ action: @escaping @Sendable (any Database) async throws -> T) async throws -> T {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            let row = try await sql.raw("""
                UPDATE job_runs SET lease_expires_at = clock_timestamp() + interval '5 minutes'
                WHERE id = \(bind: id) AND lease_id = \(bind: owner) AND lease_expires_at > clock_timestamp()
                RETURNING id
                """).first()
            guard row != nil else { throw ScheduledJobLeaseError.expired }
            return try await action(tx)
        }
    }
}
