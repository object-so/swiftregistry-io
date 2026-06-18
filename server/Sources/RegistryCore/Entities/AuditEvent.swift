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

    /// 행위자 식별 라벨(예: 이메일·user id). FK가 setNull돼도 귀속을 보존하는 **비정규화 불변 값**.
    @OptionalField(key: "actor_label")
    public var actorLabel: String?

    /// 조직 식별 라벨(예: slug). FK가 setNull돼도 테넌트 귀속을 보존하는 **비정규화 불변 값**.
    @OptionalField(key: "organization_label")
    public var organizationLabel: String?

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
        organizationLabel: String? = nil,
        actorID: User.IDValue? = nil,
        actorLabel: String? = nil,
        action: String,
        subject: String,
        detail: String? = nil
    ) {
        self.id = id
        self.$organization.id = organizationID
        self.organizationLabel = organizationLabel
        self.$actor.id = actorID
        self.actorLabel = actorLabel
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
            .field("organization_label", .string)
            .field("actor_user_id", .uuid, .references(User.schema, "id", onDelete: .setNull))
            .field("actor_label", .string)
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
