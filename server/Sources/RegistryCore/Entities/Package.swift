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

    /// 공개 범위(원시 문자열 저장 — `@Enum` Postgres 타입 없이 `ALTER TABLE ADD COLUMN`만으로 끝나는 마이그레이션
    /// 유지, `Token.scopesRaw`와 동형). 직접 읽지 말고 ``visibility``를 쓴다.
    @Field(key: "visibility")
    public var visibilityRaw: String

    /// 패키지 공개 범위. 저장값이 깨졌으면 **fail-safe로 `.private`**(보수적으로 비공개 잠금) — DB CHECK가 1차 방어.
    public var visibility: PackageVisibility {
        get { PackageVisibility(rawValue: visibilityRaw) ?? .private }
        set { visibilityRaw = newValue.rawValue }
    }

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// 검증된 ``PackageName`` 으로 생성한다. 신규 패키지는 기본 **비공개**(fail-safe) — 발행 경로가 명시 지정한다.
    public init(id: UUID? = nil, scopeID: PackageScope.IDValue, name: PackageName,
                visibility: PackageVisibility = .private) {
        self.id = id
        self.$scope.id = scopeID
        self.name = name.value
        self.visibilityRaw = visibility.rawValue
    }
}

/// `packages.visibility` 컬럼 추가(#50 — private read 인증 강제 토대). **추가형·2단계 default**:
/// 기존 행은 `public` 백필(마이그레이션 전 익명 read 동작을 전 코퍼스에 보존), **그다음** 신규 행 기본을
/// `private`(fail-safe)로. 순서가 load-bearing 하다(백필이 DEFAULT보다 먼저여야 기존=public·신규=private).
public struct AddPackageVisibility: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        // 1) nullable 컬럼 추가(기존 행은 NULL).
        try await database.schema(Package.schema)
            .field("visibility", .string)
            .update()
        guard let sql = database as? any SQLDatabase else { return }
        // 2) 기존 코퍼스를 public으로 백필(현 익명 read 동작 보존).
        try await sql.raw("UPDATE packages SET visibility = 'public' WHERE visibility IS NULL").run()
        // 3) **그다음** 신규 행 기본을 private로(fail-safe). (2)→(3) 순서가 핵심.
        try await sql.raw("ALTER TABLE packages ALTER COLUMN visibility SET DEFAULT 'private'").run()
        // 4) NOT NULL 강제.
        try await sql.raw("ALTER TABLE packages ALTER COLUMN visibility SET NOT NULL").run()
        // 5) 알려진 값만 허용(package_name_grammar·Token.scopes CHECK 패턴과 동형 — 깨진 값 2차 방어).
        try await sql.raw("""
            ALTER TABLE packages
            ADD CONSTRAINT package_visibility_known
            CHECK (visibility IN ('public', 'private'))
            """).run()
    }

    public func revert(on database: any Database) async throws {
        if let sql = database as? any SQLDatabase {
            try? await sql.raw("ALTER TABLE packages DROP CONSTRAINT IF EXISTS package_visibility_known").run()
        }
        try await database.schema(Package.schema).deleteField("visibility").update()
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

        // SE-0292 패키지 이름 문법을 DB가 강제한다(소문자 alnum 시작, 하이픈·언더스코어 선두·말미·연속
        // 금지, 1–100자). 소문자만 허용하므로 unique(scope,name)과 결합해 대소문자 무시 유일성도 보장.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE packages
                ADD CONSTRAINT package_name_grammar
                CHECK (name ~ '^[a-z0-9]([-_]?[a-z0-9])*$' AND length(name) <= 100)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Package.schema).delete()
    }
}
