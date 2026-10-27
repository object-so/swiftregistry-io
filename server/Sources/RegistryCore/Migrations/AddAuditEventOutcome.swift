import FluentKit
import SQLKit

/// Additive: preserve append-only legacy rows and accept older writers that omit the column.
public struct AddAuditEventOutcome: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(AuditEvent.schema).field("outcome", .string).update()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE audit_events ADD CONSTRAINT audit_outcome_valid
                CHECK (outcome IS NULL OR outcome IN ('success', 'failure', 'denied', 'warning', 'requested', 'unknown'))
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(AuditEvent.schema).deleteField("outcome").update()
    }
}
