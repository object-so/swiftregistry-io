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

    /// JSONB와 동일한 객체의 원문(서명·키 순서·숫자 표현 보존).
    @OptionalField(key: "metadata_raw")
    public var metadataRaw: String?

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

        // 저장 버전은 **SemVer precedence 정규형**이어야 한다(선행 0 없는 major.minor.patch, 선택
        // prerelease, build 메타데이터 금지). raw SQL/빈 init이 `01.0.0`·`1.0`·`1.0.0+ios` 등
        // 비정규형을 넣어 유니크 제약/해석을 우회하는 것을 막는다.
        if let sql = database as? any SQLDatabase {
            // SemVer prerelease 식별자 규칙까지 반영: 수치 식별자는 선행 0 금지, 빈 식별자 금지,
            // 알파뉴메릭은 letter/hyphen 포함. build 메타데이터(+)는 불허(precedence 정규형).
            try await sql.raw("""
                ALTER TABLE releases
                ADD CONSTRAINT release_version_precedence
                CHECK (version ~ '^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(-(0|[1-9][0-9]*|[0-9]*[a-zA-Z-][0-9a-zA-Z-]*)(\\.(0|[1-9][0-9]*|[0-9]*[a-zA-Z-][0-9a-zA-Z-]*))*)?$')
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Release.schema).delete()
    }
}

/// 발행된 릴리스의 정체성(version·package)을 불변으로 강제하는 미들웨어. yanking 등 다른 필드
/// 업데이트는 허용하되, 기존 릴리스의 version/package_id 변경(재키잉)은 거부한다.
public struct ReleaseMiddleware: AsyncModelMiddleware {
    public init() {}

    public func update(model: Release, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        if let id = model.id, let existing = try await Release.find(id, on: db) {
            guard existing.version == model.version, existing.$package.id == model.$package.id else {
                throw ReleaseError.identityImmutable
            }
        }
        try await next.update(model, on: db)
    }

    public func delete(model: Release, force: Bool, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        // 발행된 릴리스는 직접 삭제할 수 없다 — 해석에서 제외하려면 yanking(is_yanked) 사용.
        // package/scope/org 삭제 시 DB FK cascade로만 정리된다(미들웨어를 거치지 않음).
        throw ReleaseError.deleteNotAllowed
    }
}

/// ``Release`` 불변식 위반 사유.
public enum ReleaseError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 발행된 릴리스의 version/package는 변경할 수 없다.
    case identityImmutable
    /// 발행된 릴리스는 직접 삭제할 수 없다(yanking 사용).
    case deleteNotAllowed

    public var description: String {
        switch self {
        case .identityImmutable:
            return "발행된 릴리스의 version·package는 변경할 수 없습니다(불변)."
        case .deleteNotAllowed:
            return "발행된 릴리스는 삭제할 수 없습니다 — 해석 제외는 yanking(is_yanked)을 사용하세요."
        }
    }
}
