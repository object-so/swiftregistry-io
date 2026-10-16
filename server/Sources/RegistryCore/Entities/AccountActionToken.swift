import FluentKit
import Foundation
import SQLKit

public enum AccountActionPurpose: String, Codable, CaseIterable, Sendable {
    case passwordReset = "password_reset"
    case emailVerification = "email_verification"

    public var maximumLifetime: TimeInterval {
        switch self {
        case .passwordReset: 3600
        case .emailVerification: 86400
        }
    }
}

public enum AccountActionTokenError: Error, Equatable, Sendable {
    case invalidHash
    case invalidTargetEmail
    case invalidLifetime
}

/// Account actions store only a peppered digest. Issuance and consumption must lock the user row first.
public final class AccountActionToken: Model, @unchecked Sendable {
    public static let schema = "account_action_tokens"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "user_id")
    public var user: User

    @Field(key: "purpose")
    public var purpose: AccountActionPurpose

    @Field(key: "token_hash")
    public var tokenHash: String

    @Field(key: "target_email")
    public var targetEmail: String

    @Field(key: "issued_at")
    public var issuedAt: Date

    @Field(key: "expires_at")
    public var expiresAt: Date

    @OptionalField(key: "consumed_at")
    public var consumedAt: Date?

    public init() {}

    public init(id: UUID? = nil, userID: UUID, purpose: AccountActionPurpose, tokenHash: String,
                targetEmail: String, issuedAt: Date, expiresAt: Date) throws {
        guard Integrity.isSHA256Hex(tokenHash) else { throw AccountActionTokenError.invalidHash }
        guard !targetEmail.isEmpty, targetEmail.count <= 254,
              targetEmail == targetEmail.lowercased(),
              !targetEmail.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) })
        else { throw AccountActionTokenError.invalidTargetEmail }
        let lifetime = expiresAt.timeIntervalSince(issuedAt)
        guard issuedAt.timeIntervalSince1970.isFinite, expiresAt.timeIntervalSince1970.isFinite,
              lifetime > 0, lifetime <= purpose.maximumLifetime
        else { throw AccountActionTokenError.invalidLifetime }
        self.id = id
        self.$user.id = userID
        self.purpose = purpose
        self.tokenHash = tokenHash
        self.targetEmail = targetEmail
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }
}

public struct CreateAccountActionToken: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { database in
            try await database.schema(AccountActionToken.schema)
                .id()
                .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
                .field("purpose", .string, .required)
                .field("token_hash", .string, .required)
                .field("target_email", .string, .required)
                .field("issued_at", .datetime, .required)
                .field("expires_at", .datetime, .required)
                .field("consumed_at", .datetime)
                .unique(on: "token_hash")
                .create()
            if let sql = database as? any SQLDatabase {
                try await sql.raw("""
                    ALTER TABLE account_action_tokens
                    ADD CONSTRAINT account_action_hash CHECK (token_hash ~ '^[0-9a-f]{64}$'),
                    ADD CONSTRAINT account_action_purpose CHECK (purpose IN ('password_reset', 'email_verification')),
                    ADD CONSTRAINT account_action_target CHECK (
                        target_email <> '' AND length(target_email) <= 254
                        AND target_email = lower(target_email) AND target_email !~ '[[:space:][:cntrl:]]'
                    ),
                    ADD CONSTRAINT account_action_lifetime CHECK (
                        expires_at > issued_at AND expires_at <= issued_at +
                        CASE purpose WHEN 'password_reset' THEN INTERVAL '1 hour' ELSE INTERVAL '24 hours' END
                    )
                    """).run()
                try await sql.raw("""
                    CREATE UNIQUE INDEX account_action_one_open_per_purpose
                    ON account_action_tokens (user_id, purpose) WHERE consumed_at IS NULL
                    """).run()
            }
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(AccountActionToken.schema).delete()
    }
}
