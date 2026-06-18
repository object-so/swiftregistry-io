import FluentKit
import Foundation
import SQLKit

/// 패키지의 릴리스(버전). `(package, version)` 으로 유일하다.
/// 버전은 ``SemanticVersion`` 값 타입으로 검증한 정규형 문자열을 저장한다(SemVer precedence 동치는
/// 같은 버전으로 본다 — build 메타데이터만 다른 릴리스는 동일 버전).
public final class Release: Model, @unchecked Sendable {
    public static let schema = "releases"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "package_id")
    public var package: Package

    /// SemVer **precedence 정규형** 문자열(build 메타데이터 제외, 예: `1.2.3`, `1.2.3-rc.1`).
    /// build만 다른 버전은 동일 릴리스이므로 유니크 키가 이를 하나로 본다.
    @Field(key: "version")
    public var version: String

    /// 양도(yanked) 여부 — 해석에서 제외되지만 기존 의존성은 유지.
    @Field(key: "is_yanked")
    public var isYanked: Bool

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    /// 검증된 ``SemanticVersion`` 으로 생성한다(정규형 문자열을 저장).
    public init(id: UUID? = nil, packageID: Package.IDValue, version: SemanticVersion, isYanked: Bool = false) {
        self.id = id
        self.$package.id = packageID
        self.version = version.precedenceDescription
        self.isYanked = isYanked
    }
}

/// `releases` 테이블 생성. (package, version) 복합 유일.
public struct CreateRelease: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Release.schema)
            .id()
            .field("package_id", .uuid, .required, .references(Package.schema, "id", onDelete: .cascade))
            .field("version", .string, .required)
            .field("is_yanked", .bool, .required)
            .field("created_at", .datetime)
            .unique(on: "package_id", "version")
            .create()

        // 저장 버전은 precedence 정규형이어야 한다(build 메타데이터 금지). raw SQL/빈 init이
        // 1.0.0+ios·1.0.0+linux를 별개 행으로 넣어 유니크 제약을 우회하는 것을 막는다.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE releases
                ADD CONSTRAINT release_version_no_build
                CHECK (version NOT LIKE '%+%')
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Release.schema).delete()
    }
}
