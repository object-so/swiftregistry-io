import FluentKit
import Foundation

/// A row exists while a release is quarantined. Customer yanking is stored independently.
public final class ReleaseQuarantine: Model, @unchecked Sendable {
    public static let schema = "release_quarantines"

    @ID(custom: "release_id", generatedBy: .user)
    public var id: UUID?

    @Field(key: "created_at")
    public var createdAt: Date

    public init() {}
}

public struct CreateReleaseQuarantine: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(ReleaseQuarantine.schema)
            .field("release_id", .uuid, .identifier(auto: false), .references(Release.schema, "id", onDelete: .cascade))
            .field("created_at", .datetime, .required)
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(ReleaseQuarantine.schema).delete()
    }
}
