import FluentKit
import Foundation

/// 감사 이벤트(append-only). 조직/주체가 삭제돼도 기록은 보존하므로 FK는 선택이며 `setNull`로 끊는다.
public final class AuditEvent: Model, @unchecked Sendable {
    public static let schema = "audit_events"

    @ID(key: .id)
    public var id: UUID?

    @OptionalParent(key: "organization_id")
    public var organization: Organization?

    @OptionalParent(key: "actor_user_id")
    public var actor: User?

    /// 동작(예: `package.publish`, `token.create`).
    @Field(key: "action")
    public var action: String

    /// 대상 식별자(예: packageID, scope 이름).
    @Field(key: "subject")
    public var subject: String

    /// 부가 상세(JSON 문자열, 선택). 시크릿은 담지 않는다.
    @OptionalField(key: "detail")
    public var detail: String?

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    public init(
        id: UUID? = nil,
        organizationID: Organization.IDValue? = nil,
        actorID: User.IDValue? = nil,
        action: String,
        subject: String,
        detail: String? = nil
    ) {
        self.id = id
        self.$organization.id = organizationID
        self.$actor.id = actorID
        self.action = action
        self.subject = subject
        self.detail = detail
    }
}

/// `audit_events` 테이블 생성. 조직/주체 FK는 선택이며 부모 삭제 시 setNull(기록 보존).
public struct CreateAuditEvent: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(AuditEvent.schema)
            .id()
            .field("organization_id", .uuid, .references(Organization.schema, "id", onDelete: .setNull))
            .field("actor_user_id", .uuid, .references(User.schema, "id", onDelete: .setNull))
            .field("action", .string, .required)
            .field("subject", .string, .required)
            .field("detail", .string)
            .field("created_at", .datetime)
            .create()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(AuditEvent.schema).delete()
    }
}
