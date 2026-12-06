import FluentKit
import SQLKit

public struct AddDownloadDeliveryUsageIndexes: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            try await sql.raw("""
                CREATE INDEX download_transfer_references_usage_owner
                ON download_transfer_references (organization_id, issued_at)
                """).run()
            try await sql.raw("""
                CREATE INDEX download_delivery_events_usage_period
                ON download_delivery_events (reference_id, observed_at)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            try await sql.raw("DROP INDEX download_delivery_events_usage_period").run()
            try await sql.raw("DROP INDEX download_transfer_references_usage_owner").run()
        }
    }
}
