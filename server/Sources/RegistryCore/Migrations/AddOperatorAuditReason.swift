import FluentKit

public struct AddOperatorAuditReason: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(OperatorAuditEvent.schema).field("reason", .string).update()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(OperatorAuditEvent.schema).deleteField("reason").update()
    }
}
