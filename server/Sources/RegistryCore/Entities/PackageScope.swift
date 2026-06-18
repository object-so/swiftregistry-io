import FluentKit
import Foundation
import SQLKit

/// 등록된 패키지 스코프(예: `mona`). 조직이 소유하며 레지스트리 전역에서 유일하다.
/// 스코프 문자열은 ``Scope`` 값 타입으로 검증한 정규형(소문자)을 저장한다.
public final class PackageScope: Model, @unchecked Sendable {
    public static let schema = "scopes"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    /// 정규형(소문자) 스코프 이름(전역 유일).
    @Field(key: "name")
    public var name: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// 검증된 ``Scope`` 값 타입으로 생성한다(정규형 이름을 보장).
    public init(id: UUID? = nil, organizationID: Organization.IDValue, scope: Scope) {
        self.id = id
        self.$organization.id = organizationID
        self.name = scope.value
    }
}

/// `scopes` 테이블 생성. name 전역 유일 + 조직 FK.
public struct CreatePackageScope: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(PackageScope.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("name", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "name")
            .create()

        // SE-0292 스코프 문법을 DB가 강제한다(소문자 alnum 시작, 하이픈 선두·말미·연속 금지, 1–39자).
        // 소문자만 허용하므로 unique(name)과 결합해 대소문자 무시 유일성도 보장(Mona/mona 공존 방지).
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE scopes
                ADD CONSTRAINT scope_name_grammar
                CHECK (name ~ '^[a-z0-9](-?[a-z0-9])*$' AND length(name) <= 39)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(PackageScope.schema).delete()
    }
}
