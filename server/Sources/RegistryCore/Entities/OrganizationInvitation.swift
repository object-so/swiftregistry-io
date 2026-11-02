import FluentKit
import Foundation

/// Secrets and challenges are never persisted in plaintext.
public final class OrganizationInvitation: Model, @unchecked Sendable {
    public static let schema = "organization_invitations"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "email") public var email: String
    @Field(key: "role") public var role: MembershipRole
    @Field(key: "token_hash") public var tokenHash: String
    @OptionalField(key: "invited_by") public var invitedBy: UUID?
    @Field(key: "expires_at") public var expiresAt: Date
    @OptionalField(key: "accepted_at") public var acceptedAt: Date?
    @OptionalField(key: "revoked_at") public var revokedAt: Date?
    public init() {}
}
