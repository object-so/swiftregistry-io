import FluentKit
import Foundation

/// 패키지 ↔ 소스 저장소 매핑. ``RepositoryURL`` 정규형을 저장하며, 정규형은 레지스트리 전역에서
/// 유일하다 — 동일 저장소를 가리키는 서로 다른 표기의 중복 등록(충돌)을 거부한다.
public final class RepositoryMapping: Model, @unchecked Sendable {
    public static let schema = "repository_mappings"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "package_id")
    public var package: Package

    /// ``RepositoryURL/canonical`` 정규형(전역 유일).
    @Field(key: "canonical_url")
    public var canonicalURL: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// 검증된 ``RepositoryURL`` 로 생성한다(정규형을 저장).
    public init(id: UUID? = nil, packageID: Package.IDValue, repositoryURL: RepositoryURL) {
        self.id = id
        self.$package.id = packageID
        self.canonicalURL = repositoryURL.canonical
    }
}

/// `repository_mappings` 테이블 생성. canonical_url 전역 유일(충돌 감지) + package당 1개.
public struct CreateRepositoryMapping: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(RepositoryMapping.schema)
            .id()
            .field("package_id", .uuid, .required, .references(Package.schema, "id", onDelete: .cascade))
            .field("canonical_url", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "package_id")
            .unique(on: "canonical_url")
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(RepositoryMapping.schema).delete()
    }
}
