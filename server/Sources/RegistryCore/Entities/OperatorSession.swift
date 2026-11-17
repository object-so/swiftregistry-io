import FluentKit
import Foundation

public final class OperatorSession: Model, @unchecked Sendable {
    public static let schema = "operator_sessions"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "operator_id") public var account: OperatorAccount
    @Field(key: "token_hash") public var tokenHash: String
    @Field(key: "authenticated_at") public var authenticatedAt: Date
    @Field(key: "expires_at") public var expiresAt: Date
    @Field(key: "idle_expires_at") public var idleExpiresAt: Date
    @OptionalField(key: "revoked_at") public var revokedAt: Date?
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?
    public init() {}
}
