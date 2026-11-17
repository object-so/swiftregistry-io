import FluentKit
import Foundation

public enum OperatorChallengePurpose: String, Codable, Sendable {
    case login
    case enrollment
    case reauthentication
}

public final class OperatorChallenge: Model, @unchecked Sendable {
    public static let schema = "operator_challenges"
    @ID(key: .id) public var id: UUID?
    @OptionalParent(key: "operator_id") public var account: OperatorAccount?
    @Field(key: "purpose") public var purpose: OperatorChallengePurpose
    @Field(key: "token_hash") public var tokenHash: String
    @Field(key: "binding_hash") public var bindingHash: String
    @Field(key: "context") public var context: Data
    @Field(key: "expires_at") public var expiresAt: Date
    @Field(key: "created_at") public var createdAt: Date
    public init() {}
}
