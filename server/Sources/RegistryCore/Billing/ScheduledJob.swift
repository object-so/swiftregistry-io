import FluentKit
import Foundation
import SQLKit

public protocol ScheduledJob: Sendable {
    var name: String { get }
    var interval: TimeInterval { get }
    func run(_ db: any Database) async throws
    /// Runs only after the selection/work transaction has committed.
    func afterRun() async throws
}

public extension ScheduledJob {
    func afterRun() async throws {}
}

public enum JobScheduler {
    /// 잠금과 실행 키, 작업의 쓰기를 한 트랜잭션으로 묶는다.
    @discardableResult
    public static func run(_ job: any ScheduledJob, on database: any Database, at: Date = Date()) async throws -> Bool {
        precondition(job.interval.isFinite && job.interval > 0)
        let periodKey = "tick:\(Int64(floor(at.timeIntervalSince1970 / job.interval)))"
        let ran = try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            let row = try await sql.raw("SELECT pg_try_advisory_xact_lock(hashtext('job:' || \(bind: job.name))) AS acquired").first()
            guard try row?.decode(column: "acquired", as: Bool.self) == true else { return false }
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
}
