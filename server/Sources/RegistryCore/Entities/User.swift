import FluentKit
import Foundation
import SQLKit

/// 사용자 계정. 조직 멤버십·토큰·감사 이벤트의 주체.
public final class User: Model, @unchecked Sendable {
    public static let schema = "users"

    @ID(key: .id)
    public var id: UUID?

    /// 로그인 이메일(유일).
    @Field(key: "email")
    public var email: String

    /// 표시 이름.
    @Field(key: "name")
    public var name: String

    /// 비밀번호 해시(Argon2id/bcrypt). 평문은 절대 저장하지 않는다. NULL이면 비밀번호 로그인 미설정
    /// (예: 시드/외부 인증 계정) — 비밀번호 검증 경로는 NULL일 때 **fail-closed**(인증 거부)한다.
    @OptionalField(key: "password_hash")
    public var passwordHash: String?

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// 이메일은 **소문자 정규형**으로 저장한다 — 대소문자만 다른 이메일이 한 사람을 중복 계정으로
    /// 쪼개는 것을 막는다(멤버십·토큰·감사 귀속 분리 방지). `passwordHash`는 이미 해시된 값만 받는다(평문 금지).
    public init(id: UUID? = nil, email: String, name: String, passwordHash: String? = nil) {
        self.id = id
        self.email = email.lowercased()
        self.name = name
        self.passwordHash = passwordHash
    }
}

/// `users.password_hash`(nullable) 추가. 기존 `CreateUser`를 변경하지 않고 별도 마이그레이션으로 더해
/// fresh-install 멱등성을 보존한다. 컬럼만 추가하므로 부모 테이블 FK 순서 제약과 무관하다.
public struct AddPasswordHashToUser: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(User.schema).field("password_hash", .string).update()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(User.schema).deleteField("password_hash").update()
    }
}

/// `users` 테이블 생성. email 유일 제약.
public struct CreateUser: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(User.schema)
            .id()
            .field("email", .string, .required)
            .field("name", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "email")
            .create()

        // 이메일 소문자 강제: unique(email)과 결합해 대소문자 무시 유일성을 보장한다
        // (Mona@Example.com 과 mona@example.com 공존 방지).
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE users
                ADD CONSTRAINT user_email_lowercased
                CHECK (email = lower(email))
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(User.schema).delete()
    }
}
