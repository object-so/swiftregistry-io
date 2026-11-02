import FluentKit
import Foundation
import SQLKit

public final class TransferRecord: Model, @unchecked Sendable {
    public static let schema = "transfer_records"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    @Parent(key: "artifact_id")
    public var artifact: Artifact

    @Field(key: "requester")
    public var requester: String

    @Field(key: "bucket_start")
    public var bucketStart: Date

    @Field(key: "bytes")
    public var bytes: Int64

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}
}

public struct CreateTransferRecord: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(TransferRecord.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("artifact_id", .uuid, .required, .references(Artifact.schema, "id"))
            .field("requester", .string, .required)
            .field("bucket_start", .datetime, .required)
            .field("bytes", .int64, .required)
            .field("created_at", .datetime)
            .unique(on: "organization_id", "artifact_id", "requester", "bucket_start")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE transfer_records
                ADD CONSTRAINT transfer_bytes_nonnegative CHECK (bytes >= 0),
                ADD CONSTRAINT transfer_requester_known CHECK (requester = 'anonymous' OR
                    requester ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'),
                ADD CONSTRAINT transfer_bucket_aligned CHECK (mod(extract(epoch FROM bucket_start), 600) = 0)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(TransferRecord.schema).delete()
    }
}
