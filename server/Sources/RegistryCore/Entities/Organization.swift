import FluentKit
import Foundation

/// 조직(테넌트). 스코프·멤버십·토큰·미러·감사 이벤트의 소유 경계.
public final class Organization: Model, @unchecked Sendable {
    public static let schema = "organizations"

    @ID(key: .id)
    public var id: UUID?

    /// 표시 이름.
    @Field(key: "name")
    public var name: String

    /// URL 안전 슬러그(유일).
    @Field(key: "slug")
    public var slug: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    public init(id: UUID? = nil, name: String, slug: String) {
        self.id = id
        self.name = name
        self.slug = slug
    }
}

/// `organizations` 테이블 생성. slug 유일 제약.
public struct CreateOrganization: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Organization.schema)
            .id()
            .field("name", .string, .required)
            .field("slug", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "slug")
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Organization.schema).delete()
    }
}
