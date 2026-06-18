import FluentKit
import Foundation
import SQLKit

/// 패키지. 스코프에 속하며 `(scope, name)` 으로 유일하다(= ``PackageIdentifier``).
/// 이름은 ``PackageName`` 값 타입으로 검증한 정규형(소문자)을 저장한다.
public final class Package: Model, @unchecked Sendable {
    public static let schema = "packages"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "scope_id")
    public var scope: PackageScope

    /// 정규형(소문자) 패키지 이름.
    @Field(key: "name")
    public var name: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// 검증된 ``PackageName`` 으로 생성한다.
    public init(id: UUID? = nil, scopeID: PackageScope.IDValue, name: PackageName) {
        self.id = id
        self.$scope.id = scopeID
        self.name = name.value
    }
}

/// `packages` 테이블 생성. (scope, name) 복합 유일 = packageID 유일.
public struct CreatePackage: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Package.schema)
            .id()
            .field("scope_id", .uuid, .required, .references(PackageScope.schema, "id", onDelete: .cascade))
            .field("name", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "scope_id", "name")
            .create()

        // 정규화(소문자) 강제: unique(scope,name)과 결합해 스코프 내 대소문자 무시 유일성 보장.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE packages
                ADD CONSTRAINT package_name_lowercased
                CHECK (name = lower(name))
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Package.schema).delete()
    }
}
