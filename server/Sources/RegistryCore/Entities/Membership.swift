import FluentKit
import Foundation
import SQLKit

/// 사용자↔조직 멤버십과 역할.
public final class Membership: Model, @unchecked Sendable {
    public static let schema = "memberships"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "user_id")
    public var user: User

    @Parent(key: "organization_id")
    public var organization: Organization

    /// 역할. String raw value로 저장한다(DB enum 타입 대신 — 이식성·마이그레이션 단순화).
    @Field(key: "role")
    public var role: MembershipRole

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    public init(id: UUID? = nil, userID: User.IDValue, organizationID: Organization.IDValue, role: MembershipRole) {
        self.id = id
        self.$user.id = userID
        self.$organization.id = organizationID
        self.role = role
    }
}

/// `memberships` 테이블 생성. (user, organization) 복합 유일 + FK.
public struct CreateMembership: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Membership.schema)
            .id()
            .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("role", .string, .required)
            .field("created_at", .datetime)
            .unique(on: "user_id", "organization_id")
            .create()

        // role은 String 컬럼이므로 알려진 값만 허용한다(raw SQL/import row가 Fluent 디코드 시 실패하지 않게).
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE memberships
                ADD CONSTRAINT membership_role_known
                CHECK (role IN ('owner', 'admin', 'member'))
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Membership.schema).delete()
    }
}
