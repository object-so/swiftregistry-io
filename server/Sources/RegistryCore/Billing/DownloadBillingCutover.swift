import FluentKit
import Foundation
import SQLKit

public struct DownloadBillingCutover: Sendable {
    public enum Rejection: Error { case scheduled, incompleteEvidence }

    public struct Readiness: Sendable {
        public let caughtUp: Bool
        public let publicDelivery: Bool
        public let signedDelivery: Bool
        public let scheduledAt: Date?

        public var ready: Bool { caughtUp && publicDelivery && signedDelivery && scheduledAt == nil }
    }

    let database: any Database

    public init(database: any Database) { self.database = database }

    public func readiness(verifiedSince: Date) async throws -> Readiness {
        try await Self.readiness(on: database, verifiedSince: verifiedSince)
    }

    public func schedule(at cutover: Date, verifiedSince: Date) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            // Do not schedule concurrently with a checkpoint losing its ready status or another operator.
            try await sql.raw("LOCK TABLE download_delivery_spool_checkpoint IN SHARE MODE").run()
            try await sql.raw("LOCK TABLE download_transfer_billing_cutover IN SHARE ROW EXCLUSIVE MODE").run()
            let readiness = try await Self.readiness(on: tx, verifiedSince: verifiedSince)
            guard readiness.scheduledAt == nil else { throw Rejection.scheduled }
            guard readiness.ready else { throw Rejection.incompleteEvidence }
            try await sql.raw("INSERT INTO download_transfer_billing_cutover (effective_at) VALUES (\(bind: cutover))").run()
        }
    }

    private static func readiness(on database: any Database, verifiedSince: Date) async throws -> Readiness {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        // Two worker polling intervals. A stale, missing or explicitly failed poll is insufficient.
        guard let row = try await sql.raw("""
            WITH check_at AS MATERIALIZED (SELECT clock_timestamp() AS at)
            SELECT EXISTS (
                SELECT 1 FROM download_delivery_spool_checkpoint
                WHERE drained_at >= GREATEST(\(bind: verifiedSince), check_at.at - interval '120 seconds')
                  AND drained_at <= check_at.at
              ) AS caught_up,
              EXISTS (
                SELECT 1 FROM download_delivery_events event
                JOIN download_transfer_references reference ON reference.id = event.reference_id
                WHERE reference.source = 'registry' AND event.observed_at >= \(bind: verifiedSince)
                  AND event.observed_at <= check_at.at
              ) AS public_delivery,
              EXISTS (
                SELECT 1 FROM download_delivery_events event
                JOIN download_transfer_references reference ON reference.id = event.reference_id
                WHERE reference.source = 'signed' AND event.observed_at >= \(bind: verifiedSince)
                  AND event.observed_at <= check_at.at
              ) AS signed_delivery,
              (SELECT effective_at FROM download_transfer_billing_cutover) AS scheduled_at
            FROM check_at
            """).first()
        else { throw Rejection.incompleteEvidence }
        return try Readiness(caughtUp: row.decode(column: "caught_up", as: Bool.self),
                             publicDelivery: row.decode(column: "public_delivery", as: Bool.self),
                             signedDelivery: row.decode(column: "signed_delivery", as: Bool.self),
                             scheduledAt: row.decode(column: "scheduled_at", as: Date?.self))
    }
}

public struct AddDownloadDeliverySpoolReadiness: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("ALTER TABLE download_delivery_spool_checkpoint ADD COLUMN drained_at TIMESTAMPTZ").run()
    }

    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("ALTER TABLE download_delivery_spool_checkpoint DROP COLUMN drained_at").run()
    }
}
