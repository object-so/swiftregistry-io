import FluentKit
import Foundation

public final class JobRun: Model, @unchecked Sendable {
    public static let schema = "job_runs"

    @ID(key: .id)
    public var id: UUID?

    @Field(key: "job")
    public var job: String

    @Field(key: "period_key")
    public var periodKey: String

    @Field(key: "completed_at")
    public var completedAt: Date

    @OptionalField(key: "lease_id")
    var leaseID: UUID?

    @OptionalField(key: "lease_expires_at")
    var leaseExpiresAt: Date?

    public init() {}
}

public struct CreateJobRun: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(JobRun.schema)
            .id()
            .field("job", .string, .required)
            .field("period_key", .string, .required)
            .field("completed_at", .datetime, .required)
            .unique(on: "job", "period_key")
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(JobRun.schema).delete()
    }
}

struct AddScheduledJobLease: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(JobRun.schema)
            .field("lease_id", .uuid)
            .field("lease_expires_at", .datetime)
            .update()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(JobRun.schema)
            .deleteField("lease_id")
            .deleteField("lease_expires_at")
            .update()
    }
}
