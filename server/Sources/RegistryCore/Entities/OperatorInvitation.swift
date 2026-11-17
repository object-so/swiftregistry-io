import FluentKit
import Foundation

public final class OperatorInvitation: Model, @unchecked Sendable {
    public static let schema = "operator_invitations"
    @ID(key: .id) public var id: UUID?
    @Field(key: "email") public var email: String
    @Field(key: "role") public var role: OperatorRole
    @Field(key: "token_hash") public var tokenHash: String
    @OptionalParent(key: "issued_by") public var issuer: OperatorAccount?
    @Field(key: "expires_at") public var expiresAt: Date
    @OptionalField(key: "delivery_confirmed_at") public var deliveryConfirmedAt: Date?
    @OptionalField(key: "accepted_at") public var acceptedAt: Date?
    @OptionalField(key: "cancelled_at") public var cancelledAt: Date?
    @Field(key: "created_at") public var createdAt: Date
    public init() {}
}
