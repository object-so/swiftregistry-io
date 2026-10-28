import FluentKit
import Foundation
import SQLKit

/// API 토큰. **평문 토큰은 절대 저장하지 않고** SHA-256 해시만 보관한다(유일).
/// 조직 토큰(user 없음) 또는 사용자 토큰(organization 선택) 형태를 모두 지원한다.
public final class Token: Model, @unchecked Sendable {
    public static let schema = "tokens"

    @ID(key: .id)
    public var id: UUID?

    @OptionalParent(key: "organization_id")
    public var organization: Organization?

    @OptionalParent(key: "user_id")
    public var user: User?

    /// 표시 이름(예: "ci-deploy").
    @Field(key: "name")
    public var name: String

    /// 토큰의 SHA-256 해시(소문자 hex, 유일). 평문은 발급 시 1회만 노출한다.
    @Field(key: "token_hash")
    public var tokenHash: String

    /// 권한 범위. 콤마로 구분한 raw value 문자열로 저장한다.
    @Field(key: "scopes")
    public var scopesRaw: String

    @OptionalField(key: "last_used_at")
    public var lastUsedAt: Date?

    /// 마지막 사용 시점의 클라이언트 IP(감사·남용 탐지). 미사용 토큰은 NULL.
    @OptionalField(key: "last_used_ip")
    public var lastUsedIP: String?

    @OptionalField(key: "expires_at")
    public var expiresAt: Date?

    /// 폐기(revoke) 시각. NULL이면 유효(만료는 별도 `expires_at`). 폐기된 토큰은 인증 시 거부한다.
    @OptionalField(key: "revoked_at")
    public var revokedAt: Date?

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    /// 토큰을 생성한다. **조직 또는 사용자 중 최소 하나의 소유자**가 있어야 한다(테넌트/주체 경계 없는
    /// 토큰을 막는다).
    /// - Throws: 소유자가 없으면 ``TokenError/ownerRequired``.
    public init(
        id: UUID? = nil,
        organizationID: Organization.IDValue? = nil,
        userID: User.IDValue? = nil,
        name: String,
        tokenHash: String,
        scopes: [TokenScope],
        expiresAt: Date? = nil
    ) throws {
        guard organizationID != nil || userID != nil else {
            throw TokenError.ownerRequired
        }
        // 평문 토큰을 실수로 저장하지 않도록 SHA-256 hex 형식을 강제한다.
        guard Integrity.isSHA256Hex(tokenHash) else {
            throw TokenError.invalidHash
        }
        self.id = id
        self.$organization.id = organizationID
        self.$user.id = userID
        self.name = name
        self.tokenHash = tokenHash
        self.scopesRaw = Self.encode(scopes)
        self.expiresAt = expiresAt
    }

    /// 저장된 raw 문자열에서 디코드한 권한 범위.
    public var scopes: [TokenScope] {
        get { scopesRaw.split(separator: ",").compactMap { TokenScope(rawValue: String($0)) } }
        set { scopesRaw = Self.encode(newValue) }
    }

    private static func encode(_ scopes: [TokenScope]) -> String {
        scopes.map(\.rawValue).joined(separator: ",")
    }
}

/// ``Token`` 구성 실패 사유.
public enum TokenError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 조직·사용자 소유자가 모두 없음(테넌트/주체 경계 없는 토큰 금지).
    case ownerRequired
    /// token_hash가 소문자 SHA-256 hex(64자) 형식이 아님(평문 저장 방지).
    case invalidHash

    public var description: String {
        switch self {
        case .ownerRequired:
            return "토큰에는 조직 또는 사용자 소유자가 최소 하나 필요합니다."
        case .invalidHash:
            return "token_hash는 소문자 SHA-256 hex(64자)여야 합니다(평문 토큰 저장 금지)."
        }
    }
}

/// `tokens.last_used_ip`(nullable)·`revoked_at`(nullable) 추가. 기존 `CreateToken`을 변경하지 않고 별도
/// 마이그레이션으로 더해 fresh-install 멱등성을 보존한다(컬럼 추가만 — FK 순서 무관).
public struct AddTokenUsageColumns: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Token.schema)
            .field("last_used_ip", .string)
            .field("revoked_at", .datetime)
            .update()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Token.schema)
            .deleteField("last_used_ip")
            .deleteField("revoked_at")
            .update()
    }
}

/// `tokens` 테이블 생성. token_hash 유일 + organization/user FK(선택).
public struct CreateToken: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Token.schema)
            .id()
            .field("organization_id", .uuid, .references(Organization.schema, "id", onDelete: .cascade))
            .field("user_id", .uuid, .references(User.schema, "id", onDelete: .cascade))
            .field("name", .string, .required)
            .field("token_hash", .string, .required)
            .field("scopes", .string, .required)
            .field("last_used_at", .datetime)
            .field("expires_at", .datetime)
            .field("created_at", .datetime)
            .unique(on: "token_hash")
            .create()

        // DB 레벨에서 소유자 경계를 강제한다(throwing init을 우회하는 빈 init/seed/raw SQL 대비).
        // FluentKit 스키마 빌더에 CHECK API가 없어 SQLKit raw SQL을 쓴다(Postgres 등 SQL DB).
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE tokens
                ADD CONSTRAINT token_owner_required
                CHECK (organization_id IS NOT NULL OR user_id IS NOT NULL)
                """).run()
            // 평문 토큰 저장 방지: token_hash는 소문자 SHA-256 hex여야 한다.
            try await sql.raw("""
                ALTER TABLE tokens
                ADD CONSTRAINT token_hash_sha256
                CHECK (token_hash ~ '^[0-9a-f]{64}$')
                """).run()
            // scope는 알려진 값(read/write/admin)의 콤마 목록이어야 한다(빈 목록 허용). 알 수 없는
            // scope가 저장돼 getter가 조용히 권한을 바꾸는 것을 막는다.
            try await sql.raw("""
                ALTER TABLE tokens
                ADD CONSTRAINT token_scopes_known
                CHECK (scopes ~ '^(|(read|write|admin)(,(read|write|admin))*)$')
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        // 테이블 삭제 시 CHECK 제약도 함께 제거된다.
        try await database.schema(Token.schema).delete()
    }
}

/// `tokens.scopes` CHECK를 레거시(read/write/admin) + Phase 4 세분 스코프(package:*/org:*)의 **합집합**을
/// 허용하도록 넓힌다. 기존 토큰 행은 그대로 유효하고(레거시 값 계속 허용), 신규 발행이 세분 스코프를 저장할 수
/// 있게 한다. 기존 `CreateToken`을 바꾸지 않고 drop+재정의로 더한다(fresh-install 멱등성 보존).
/// Replace the constraint in one statement so a rejected check preserves its predecessor.
public struct WidenTokenScopeCheck: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        // 레거시 3 + Phase 4 5 스코프의 콤마 목록(빈 목록 허용). `:`은 Postgres regex에서 리터럴.
        try await sql.raw("""
            ALTER TABLE tokens
            DROP CONSTRAINT token_scopes_known,
            ADD CONSTRAINT token_scopes_known
            CHECK (scopes ~ '^(|(read|write|admin|package:read|package:publish|package:admin|org:read|org:admin)(,(read|write|admin|package:read|package:publish|package:admin|org:read|org:admin))*)$')
            """).run()
    }

    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        try await sql.raw("""
            ALTER TABLE tokens
            DROP CONSTRAINT token_scopes_known,
            ADD CONSTRAINT token_scopes_known
            CHECK (scopes ~ '^(|(read|write|admin)(,(read|write|admin))*)$')
            """).run()
    }
}
