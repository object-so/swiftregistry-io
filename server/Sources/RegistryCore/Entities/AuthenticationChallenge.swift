import FluentKit
import Foundation

/// Secrets and challenges are never persisted in plaintext.
public final class AuthenticationChallenge: Model, @unchecked Sendable {
    public static let schema = "authentication_challenges"
    @ID(key: .id) public var id: UUID?
    @OptionalParent(key: "user_id") public var user: User?
    @Field(key: "token_hash") public var tokenHash: String
    @Field(key: "binding_hash") public var bindingHash: String
    @Field(key: "purpose") public var purpose: String
    @OptionalField(key: "password_hash") public var passwordHash: String?
    /// Encrypted action context; legacy login and registration challenges leave this nil.
    @OptionalField(key: "context") public var context: Data?
    @Field(key: "expires_at") public var expiresAt: Date
    @Field(key: "attempts") public var attempts: Int
    public init() {}
}
