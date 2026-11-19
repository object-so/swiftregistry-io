import FluentKit
import Foundation

public final class OperatorAuditEvent: Model, @unchecked Sendable {
    public static let schema = "operator_audit_events"
    @ID(key: .id) public var id: UUID?
    @OptionalField(key: "actor_id") public var actorID: UUID?
    @OptionalField(key: "subject_id") public var subjectID: UUID?
    @Field(key: "action") public var action: String
    @OptionalField(key: "reason") public var reason: String?
    @Field(key: "outcome") public var outcome: String
    @Field(key: "created_at") public var createdAt: Date
    public init() {}
}
