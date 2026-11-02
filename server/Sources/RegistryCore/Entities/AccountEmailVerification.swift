import FluentKit
import Foundation
import SQLKit

public enum AccountEmailVerificationError: Error, Equatable, Sendable {
    case invalidEmail
    case invalidTimestamp
}

/// A persistent proof for a specific email; match it to the current user email before treating the account as verified.
public final class AccountEmailVerification: Model, @unchecked Sendable {
    public static let schema = "account_email_verifications"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "user_id")
    public var user: User

    @Field(key: "email")
    public var email: String

    @Field(key: "verified_at")
    public var verifiedAt: Date

    public init() {}

    public init(userID: UUID, email: String, verifiedAt: Date) throws {
        guard !email.isEmpty, email.count <= 254, email == email.lowercased(),
              !email.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) })
        else { throw AccountEmailVerificationError.invalidEmail }
        guard verifiedAt.timeIntervalSince1970.isFinite else { throw AccountEmailVerificationError.invalidTimestamp }
        self.$user.id = userID
        self.email = email
        self.verifiedAt = verifiedAt
    }
}

public struct CreateAccountEmailVerification: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            try await tx.schema(AccountEmailVerification.schema)
                .id()
                .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
                .field("email", .string, .required)
                .field("verified_at", .datetime, .required)
                .unique(on: "user_id")
                .create()
            if let sql = tx as? any SQLDatabase {
                try await sql.raw("""
                    ALTER TABLE account_email_verifications
                    ADD CONSTRAINT account_verified_email CHECK (
                        email <> '' AND length(email) <= 254 AND email = lower(email)
                        AND email !~ '[[:space:][:cntrl:]]'
                    ),
                    ADD CONSTRAINT account_verified_at_finite CHECK (isfinite(verified_at))
                    """).run()
            }
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(AccountEmailVerification.schema).delete()
    }
}
