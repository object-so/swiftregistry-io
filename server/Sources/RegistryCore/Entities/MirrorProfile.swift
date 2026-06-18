import FluentKit
import Foundation

/// 조직의 업스트림 미러 설정(Git 또는 레지스트리 미러). `(organization, name)` 으로 유일.
public final class MirrorProfile: Model, @unchecked Sendable {
    public static let schema = "mirror_profiles"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    /// 조직 내 식별 이름.
    @Field(key: "name")
    public var name: String

    /// 미러 종류. String raw value로 저장.
    @Field(key: "kind")
    public var kind: MirrorKind

    /// 업스트림 엔드포인트 URL.
    @Field(key: "upstream_url")
    public var upstreamURL: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    public init(
        id: UUID? = nil,
        organizationID: Organization.IDValue,
        name: String,
        kind: MirrorKind,
        upstreamURL: String
    ) {
        self.id = id
        self.$organization.id = organizationID
        self.name = name
        self.kind = kind
        self.upstreamURL = upstreamURL
    }
}

/// `mirror_profiles` 테이블 생성. (organization, name) 복합 유일.
public struct CreateMirrorProfile: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(MirrorProfile.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("name", .string, .required)
            .field("kind", .string, .required)
            .field("upstream_url", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "organization_id", "name")
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(MirrorProfile.schema).delete()
    }
}
