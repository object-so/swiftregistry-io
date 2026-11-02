import FluentKit
import Foundation

/// Secrets and challenges are never persisted in plaintext.
public final class UserTOTP: Model, @unchecked Sendable {
    public static let schema = "user_totp"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "user_id") public var user: User
    @Field(key: "encrypted_secret") public var encryptedSecret: Data
    @OptionalField(key: "confirmed_at") public var confirmedAt: Date?
    @OptionalField(key: "last_used_step") public var lastUsedStep: Int64?
    public init() {}
}
