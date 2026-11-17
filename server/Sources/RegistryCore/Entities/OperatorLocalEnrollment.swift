import FluentKit
import Foundation

public enum OperatorLocalEnrollmentKind: String, Codable, Sendable {
    case bootstrap
    case recovery
}

/// Local authority evidence describes technical access, never authenticated human approval.
public final class OperatorLocalEnrollment: Model, @unchecked Sendable {
    public static let schema = "operator_local_enrollments"

    @ID(key: .id) public var id: UUID?
    @Parent(key: "invitation_id") public var invitation: OperatorInvitation
    @Field(key: "kind") public var kind: OperatorLocalEnrollmentKind
    @Field(key: "relying_party_id") public var relyingPartyID: String
    @OptionalField(key: "target_id") public var targetID: UUID?
    @Field(key: "incident_id") public var incidentID: String
    @Field(key: "reason") public var reason: String
    @Field(key: "authority") public var authority: String
    @Field(key: "generation") public var generation: Int
    @Field(key: "created_at") public var createdAt: Date
    @OptionalField(key: "completed_at") public var completedAt: Date?

    public init() {}

    public init(id: UUID, invitationID: UUID, kind: OperatorLocalEnrollmentKind, relyingPartyID: String, targetID: UUID?,
                incidentID: String, reason: String, authority: String, now: Date = Date()) throws {
        guard (kind == .recovery) == (targetID != nil) else { throw ValidationError.invalidTarget }
        func checked(_ value: String, limit: Int) throws -> String {
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf8.count <= limit,
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw ValidationError.invalidEvidence
            }
            return value
        }
        self.id = id
        $invitation.id = invitationID
        self.kind = kind
        self.relyingPartyID = try checked(relyingPartyID, limit: 253)
        self.targetID = targetID
        self.incidentID = try checked(incidentID, limit: 200)
        self.reason = try checked(reason, limit: 1000)
        self.authority = try checked(authority, limit: 1000)
        generation = 1
        createdAt = now
        completedAt = nil
    }

    public enum ValidationError: Error, Equatable, Sendable {
        case invalidTarget
        case invalidEvidence
    }
}
