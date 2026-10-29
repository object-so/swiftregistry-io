import FluentKit
import Foundation
import SQLKit

public enum AuditOutcome: String, Codable, Sendable, Equatable, CaseIterable {
    case success, failure, denied, warning, requested, unknown
}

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

    @OptionalField(key: "outcome")
    public var outcomeRaw: String?

    /// Legacy rows and older writers have no result; never infer success from the action name.
    public var outcome: AuditOutcome {
        get { outcomeRaw.flatMap(AuditOutcome.init(rawValue:)) ?? .unknown }
        set { outcomeRaw = newValue.rawValue }
    }

    /// 부가 상세(JSON 문자열, 선택). 시크릿은 담지 않는다.
    @OptionalField(key: "detail")
    public var detail: String?

    /// 작업을 일으킨 요청의 클라이언트 IP(감사). 내부/시드 작업은 NULL. 시크릿을 담지 않는다.
    @OptionalField(key: "ip")
    public var ip: String?

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    /// 감사 이벤트를 생성한다. FK ID를 주면 **대응하는 비정규화 라벨도 함께** 주어야 한다 — 부모가
    /// 삭제(setNull)된 뒤에도 귀속(누가/어느 테넌트)을 보존하기 위함.
    /// - Throws: ID가 있는데 라벨이 없으면 ``AuditEventError``.
    public init(
        id: UUID? = nil,
        organizationID: Organization.IDValue? = nil,
        organizationLabel: String? = nil,
        actorID: User.IDValue? = nil,
        actorLabel: String? = nil,
        action: String,
        subject: String,
        detail: String? = nil,
        outcome: AuditOutcome = .unknown
    ) throws {
        func isBlank(_ value: String?) -> Bool {
            (value?.trimmingCharacters(in: .whitespacesAndNewlines)).map(\.isEmpty) ?? true
        }
        if organizationID != nil && isBlank(organizationLabel) {
            throw AuditEventError.missingOrganizationLabel
        }
        if actorID != nil && isBlank(actorLabel) {
            throw AuditEventError.missingActorLabel
        }
        guard !isBlank(action) else { throw AuditEventError.blankAction }
        guard !isBlank(subject) else { throw AuditEventError.blankSubject }
        self.id = id
        self.$organization.id = organizationID
        self.organizationLabel = organizationLabel
        self.$actor.id = actorID
        self.actorLabel = actorLabel
        self.action = action
        self.subject = subject
        self.outcome = outcome
        self.detail = detail
    }
}

/// ``AuditEvent`` 구성 실패 사유.
public enum AuditEventError: Error, Equatable, Sendable, CustomStringConvertible {
    /// organizationID가 있는데 organizationLabel이 없음(setNull 후 귀속 소실 방지).
    case missingOrganizationLabel
    /// actorID가 있는데 actorLabel이 없음.
    case missingActorLabel
    /// action이 비어 있음.
    case blankAction
    /// subject가 비어 있음.
    case blankSubject

    public var description: String {
        switch self {
        case .missingOrganizationLabel:
            return "organizationID를 지정하면 organizationLabel(비정규화 귀속)도 함께 지정해야 합니다."
        case .missingActorLabel:
            return "actorID를 지정하면 actorLabel(비정규화 귀속)도 함께 지정해야 합니다."
        case .blankAction:
            return "감사 이벤트 action은 비어 있을 수 없습니다."
        case .blankSubject:
            return "감사 이벤트 subject는 비어 있을 수 없습니다."
        }
    }
}

/// `audit_events.ip`(nullable) 추가. 기존 `CreateAuditEvent`를 변경하지 않고 별도 마이그레이션으로 더해
/// fresh-install 멱등성을 보존한다(컬럼 추가만).
public struct AddAuditEventIP: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(AuditEvent.schema).field("ip", .string).update()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(AuditEvent.schema).deleteField("ip").update()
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

        // FK가 있으면 대응 비정규화 라벨도 있어야 한다(setNull 후에도 귀속 보존). raw SQL/빈 init 우회 방지.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE audit_events
                ADD CONSTRAINT audit_label_with_fk
                CHECK (
                    (organization_id IS NULL OR (organization_label IS NOT NULL AND length(btrim(organization_label, E' \\t\\n\\r\\f\\x0B')) > 0))
                    AND (actor_user_id IS NULL OR (actor_label IS NOT NULL AND length(btrim(actor_label, E' \\t\\n\\r\\f\\x0B')) > 0))
                )
                """).run()
            // action/subject는 의미 있는(비어 있지 않은) 값이어야 한다(append-only라 사후 보정 불가).
            try await sql.raw("""
                ALTER TABLE audit_events
                ADD CONSTRAINT audit_action_subject_present
                CHECK (
                    length(btrim(action, E' \\t\\n\\r\\f\\x0B')) > 0
                    AND length(btrim(subject, E' \\t\\n\\r\\f\\x0B')) > 0
                )
                """).run()
            // append-only 감사 행은 사후 보정 경로가 없으므로 시각을 필수화한다(raw import 시 기본값 보장).
            try await sql.raw("ALTER TABLE audit_events ALTER COLUMN created_at SET DEFAULT now()").run()
            try await sql.raw("ALTER TABLE audit_events ALTER COLUMN created_at SET NOT NULL").run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(AuditEvent.schema).delete()
    }
}


/// `audit_events`에 org 감사 조회(`GET /api/orgs/:id/audit`, #183)의 접근 패턴을 지원하는 복합 인덱스를 더한다.
/// 쿼리는 `organization_id` 필터 + `created_at DESC, id DESC` 정렬이라, append-only·전 org 공유 테이블이 커지면
/// 인덱스 없이는 스캔+정렬로 저하된다. 기존 `CreateAuditEvent`를 건드리지 않고 별도 마이그레이션으로 더한다(멱등).
/// ponytail: 단일 복합 인덱스 `(organization_id, created_at DESC, id DESC)`. action 필터는 org 프리픽스로 좁힌 뒤
/// 인라인 필터(대부분 org별 이벤트 수가 작아 충분) — action 필터가 실측 핫하면 `(org, action, created_at, id)` 추가.
public struct AddAuditEventOrgCreatedIndex: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        try await sql.raw("""
            CREATE INDEX IF NOT EXISTS idx_audit_events_org_created
            ON audit_events (organization_id, created_at DESC, id DESC)
            """).run()
    }

    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        try await sql.raw("DROP INDEX IF EXISTS idx_audit_events_org_created").run()
    }
}
