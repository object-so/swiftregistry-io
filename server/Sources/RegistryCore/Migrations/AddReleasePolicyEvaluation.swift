import FluentKit

public struct AddReleasePolicyEvaluation: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Release.schema)
            .field("supply_chain_policy_audit_id", .uuid, .references(AuditEvent.schema, "id", onDelete: .setNull))
            .update()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Release.schema)
            .deleteField("supply_chain_policy_audit_id")
            .update()
    }
}
