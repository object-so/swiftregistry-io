import FluentKit
import Foundation

/// Secrets and challenges are never persisted in plaintext.
public final class UserRecoveryCode: Model, @unchecked Sendable {
    public static let schema = "user_recovery_codes"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "user_id") public var user: User
    @Field(key: "code_hash") public var codeHash: String
    @OptionalField(key: "used_at") public var usedAt: Date?
    public init() {}
}
