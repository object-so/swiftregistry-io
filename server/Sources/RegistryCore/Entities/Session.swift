import FluentKit
import Foundation
import SQLKit

/// 대시보드 로그인 세션. **세션 토큰 평문은 절대 저장하지 않고** peppered SHA-256 해시만 보관한다(API 토큰과
/// 동형). 쿠키는 평문 토큰을 운반하고, 서버는 해시로 조회한다. 폐기(`revoked_at`)·만료(`expires_at`)된 세션은
/// 인증에서 거부한다. 행 삭제로 즉시 폐기 가능하다(로그아웃).
public final class Session: Model, @unchecked Sendable {
    public static let schema = "sessions"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "user_id")
    public var user: User

    /// 세션 토큰의 SHA-256 해시(소문자 hex, 유일). 평문은 쿠키에만 존재한다.
    @Field(key: "token_hash")
    public var tokenHash: String

    /// 절대 만료 시각(이 시각 이후 무효).
    @Field(key: "expires_at")
    public var expiresAt: Date

    /// 폐기 시각. NULL이면 유효(만료는 별도 `expires_at`).
    @OptionalField(key: "revoked_at")
    public var revokedAt: Date?

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    /// 세션을 만든다. `tokenHash`는 소문자 SHA-256 hex여야 한다(평문 저장 방지).
    /// - Throws: 해시 형식이 잘못되면 ``SessionError/invalidHash``.
    public init(id: UUID? = nil, userID: User.IDValue, tokenHash: String, expiresAt: Date) throws {
        guard Integrity.isSHA256Hex(tokenHash) else { throw SessionError.invalidHash }
        self.id = id
        self.$user.id = userID
        self.tokenHash = tokenHash
        self.expiresAt = expiresAt
    }
}

/// ``Session`` 구성 실패 사유.
public enum SessionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// token_hash가 소문자 SHA-256 hex(64자) 형식이 아님(평문 세션 토큰 저장 방지).
    case invalidHash

    public var description: String {
        switch self {
        case .invalidHash:
            return "session token_hash는 소문자 SHA-256 hex(64자)여야 합니다(평문 저장 금지)."
        }
    }
}

/// `sessions` 테이블 생성. token_hash 유일 + user FK(cascade).
public struct CreateSession: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(Session.schema)
            .id()
            .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
            .field("token_hash", .string, .required)
            .field("expires_at", .datetime, .required)
            .field("revoked_at", .datetime)
            .field("created_at", .datetime)
            .unique(on: "token_hash")
            .create()

        // 평문 세션 토큰 저장 방지: token_hash는 소문자 SHA-256 hex여야 한다(Token과 동일 정책).
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE sessions
                ADD CONSTRAINT session_token_hash_sha256
                CHECK (token_hash ~ '^[0-9a-f]{64}$')
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Session.schema).delete()
    }
}
