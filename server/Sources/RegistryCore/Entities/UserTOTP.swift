import FluentKit
import Foundation
import SQLKit

/// Secrets and challenges are never persisted in plaintext.
public final class UserTOTP: Model, @unchecked Sendable {
    public static let schema = "user_totp"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "user_id") public var user: User
    @Field(key: "encrypted_secret") public var encryptedSecret: Data
    @OptionalField(key: "confirmed_at") public var confirmedAt: Date?
    @OptionalField(key: "last_used_step") public var lastUsedStep: Int64?
    @Field(key: "failed_attempts") public var failedAttempts: Int
    @OptionalField(key: "locked_until") public var lockedUntil: Date?
    public init() { failedAttempts = 0 }
}

public struct AddTOTPLockout: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(UserTOTP.schema)
            .field("failed_attempts", .int, .required, .custom(SQLColumnConstraintAlgorithm.default(0)))
            .field("locked_until", .datetime)
            .update()
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(UserTOTP.schema).deleteField("failed_attempts").deleteField("locked_until").update()
    }
}
