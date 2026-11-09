import FluentKit
import Foundation

/// Secrets and challenges are never persisted in plaintext.
public final class UserPasskey: Model, @unchecked Sendable {
    public static let schema = "user_passkeys"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "user_id") public var user: User
    @Field(key: "credential_id") public var credentialID: String
    @Field(key: "relying_party_id") public var relyingPartyID: String
    @Field(key: "public_key") public var publicKey: Data
    @Field(key: "sign_count") public var signCount: Int64
    @Field(key: "name") public var name: String
    @Field(key: "created_at") public var createdAt: Date
    @OptionalField(key: "last_used_at") public var lastUsedAt: Date?
    public init() {}
}
