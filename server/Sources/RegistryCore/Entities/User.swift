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

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// 이메일은 **소문자 정규형**으로 저장한다 — 대소문자만 다른 이메일이 한 사람을 중복 계정으로
    /// 쪼개는 것을 막는다(멤버십·토큰·감사 귀속 분리 방지).
    public init(id: UUID? = nil, email: String, name: String) {
        self.id = id
        self.email = email.lowercased()
        self.name = name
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
