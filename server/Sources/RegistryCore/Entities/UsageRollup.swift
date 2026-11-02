import FluentKit
import Foundation
import SQLKit

public final class UsageRollup: Model, @unchecked Sendable {
    public static let schema = "usage_rollups"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    @Field(key: "period")
    public var period: String

    @Field(key: "transfer_bytes")
    public var transferBytes: Int64

    @Field(key: "storage_bytes")
    public var storageBytes: Int64

    @Field(key: "computed_at")
    public var computedAt: Date

    public init() {}
}

public struct CreateUsageRollup: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(UsageRollup.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("period", .string, .required)
            .field("transfer_bytes", .int64, .required)
            .field("storage_bytes", .int64, .required)
            .field("computed_at", .datetime, .required)
            .unique(on: "organization_id", "period")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE usage_rollups
                ADD CONSTRAINT usage_period_month CHECK (period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
                ADD CONSTRAINT usage_transfer_nonnegative CHECK (transfer_bytes >= 0),
                ADD CONSTRAINT usage_storage_nonnegative CHECK (storage_bytes >= 0)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(UsageRollup.schema).delete()
    }
}
