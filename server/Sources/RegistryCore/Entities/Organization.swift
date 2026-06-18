import FluentKit
import Foundation
import SQLKit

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

    /// 조직을 생성한다. slug는 URL-safe 테넌트 식별자이므로 검증 후 **소문자 정규형**으로 저장한다
    /// (ASCII alnum 시작, 하이픈 선두·말미·연속 금지, 1–63자).
    /// - Throws: slug 규칙 위반 시 ``OrganizationError/invalidSlug(_:)``.
    public init(id: UUID? = nil, name: String, slug: String) throws {
        guard IdentifierRules.isValid(slug, separators: ["-"], maxLength: 63) else {
            throw OrganizationError.invalidSlug(slug)
        }
        self.id = id
        self.name = name
        self.slug = slug.lowercased()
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

        // slug 문법을 DB가 강제한다(소문자 alnum 시작, 하이픈 선두·말미·연속 금지, 1–63자).
        // 소문자만 허용하므로 unique(slug)와 결합해 Acme/acme 공존을 막는다.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE organizations
                ADD CONSTRAINT org_slug_grammar
                CHECK (slug ~ '^[a-z0-9](-?[a-z0-9])*$' AND length(slug) <= 63)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Organization.schema).delete()
    }
}

/// ``Organization`` 구성 실패 사유.
public enum OrganizationError: Error, Equatable, Sendable, CustomStringConvertible {
    /// slug가 URL-safe 문법(소문자 alnum·하이픈, 1–63자)을 위반함.
    case invalidSlug(String)

    public var description: String {
        switch self {
        case .invalidSlug(let raw):
            return "유효하지 않은 조직 slug '\(raw)': 소문자 알파뉴메릭으로 시작하고 하이픈은 선두·말미·연속이 아닌 1–63자여야 합니다."
        }
    }
}
