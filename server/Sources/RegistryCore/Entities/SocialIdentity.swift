import FluentKit
import Foundation
import SQLKit

public enum SocialLoginProvider: String, Codable, CaseIterable, Sendable {
    case github, google

    public var issuer: String {
        self == .github ? "https://github.com" : "https://accounts.google.com"
    }
}

/// A provider subject belongs to one user; an email address never creates this relation.
public final class SocialIdentity: Model, @unchecked Sendable {
    public static let schema = "social_identities"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "user_id") public var user: User
    @Field(key: "provider") public var provider: SocialLoginProvider
    @Field(key: "issuer") public var issuer: String
    @Field(key: "subject") public var subject: String
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?

    public init() {}
    public init(provider: SocialLoginProvider, subject: String, userID: UUID) {
        self.provider = provider; issuer = provider.issuer; self.subject = subject; $user.id = userID
    }
}

/// No code, token, nonce or verifier is stored in plaintext.
public final class SocialLoginAttempt: Model, @unchecked Sendable {
    public static let schema = "social_login_attempts"
    @ID(key: .id) public var id: UUID?
    @Field(key: "provider") public var provider: SocialLoginProvider
    @Field(key: "state_hash") public var stateHash: String
    @Field(key: "binding_hash") public var bindingHash: String
    @Field(key: "context") public var context: Data
    @Field(key: "expires_at") public var expiresAt: Date
    public init() {}
}

public struct CreateSocialLogin: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(SocialIdentity.schema).id()
            .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
            .field("provider", .string, .required).field("issuer", .string, .required)
            .field("subject", .string, .required).field("created_at", .datetime)
            .unique(on: "provider", "issuer", "subject").create()
        try await database.schema(SocialLoginAttempt.schema).id()
            .field("provider", .string, .required).field("state_hash", .string, .required)
            .field("binding_hash", .string, .required).field("context", .data, .required)
            .field("expires_at", .datetime, .required).unique(on: "state_hash").create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE social_identities
                ADD CONSTRAINT social_identity_realm CHECK (
                    (provider = 'github' AND issuer = 'https://github.com') OR
                    (provider = 'google' AND issuer = 'https://accounts.google.com')),
                ADD CONSTRAINT social_identity_subject CHECK (
                    octet_length(subject) BETWEEN 1 AND 255 AND subject !~ '[[:cntrl:]]')
                """).run()
            try await sql.raw("""
                ALTER TABLE social_login_attempts
                ADD CONSTRAINT social_attempt_provider CHECK (provider IN ('github', 'google')),
                ADD CONSTRAINT social_attempt_hashes CHECK (
                    state_hash ~ '^[0-9a-f]{64}$' AND binding_hash ~ '^[0-9a-f]{64}$')
                """).run()
            try await sql.raw("CREATE INDEX social_attempt_expiry ON social_login_attempts (expires_at)").run()
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(SocialLoginAttempt.schema).delete()
        try await database.schema(SocialIdentity.schema).delete()
    }
}
