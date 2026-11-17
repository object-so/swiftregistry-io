import FluentKit
import Foundation

public final class OperatorGrant: Model, @unchecked Sendable {
    public static let schema = "operator_grants"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "operator_id") public var account: OperatorAccount
    @Field(key: "role") public var role: OperatorRole
    @Field(key: "created_at") public var createdAt: Date
    @OptionalField(key: "revoked_at") public var revokedAt: Date?
    public init() {}
}
