import FluentKit
import Foundation
import SQLKit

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

        // raw SQL 백스톱: 명백히 비정규형(https 아님·대문자·.git·userinfo)을 거부한다. 완전한
        // 정규화 동치는 RepositoryMappingMiddleware가 모든 Fluent 저장 경로에서 보장한다.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE repository_mappings
                ADD CONSTRAINT repo_mapping_canonical_shape
                CHECK (
                    canonical_url = lower(canonical_url)
                    AND canonical_url NOT LIKE '%.git'
                    AND canonical_url NOT LIKE '%@%'
                    AND canonical_url NOT LIKE '%/'
                    AND canonical_url NOT LIKE '%?%'
                    AND canonical_url NOT LIKE '%#%'
                    AND canonical_url ~ '^https://[^/]+/[^/]+/[^/]+'
                    AND canonical_url NOT LIKE '%/../%'
                    AND canonical_url NOT LIKE '%/..'
                    AND canonical_url NOT LIKE '%/./%'
                    AND canonical_url NOT LIKE '%/.'
                )
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(RepositoryMapping.schema).delete()
    }
}

/// 모든 Fluent 저장 경로에서 canonical_url을 ``RepositoryURL`` 정규형으로 강제·정규화하는 미들웨어.
/// 빈 init/seed/import로 비정규형이 저장돼 충돌 감지가 깨지는 것을 막는다.
public struct RepositoryMappingMiddleware: AsyncModelMiddleware {
    public init() {}

    public func create(model: RepositoryMapping, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        model.canonicalURL = try RepositoryURL(model.canonicalURL).canonical
        try await next.create(model, on: db)
    }

    public func update(model: RepositoryMapping, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        model.canonicalURL = try RepositoryURL(model.canonicalURL).canonical
        try await next.update(model, on: db)
    }
}
