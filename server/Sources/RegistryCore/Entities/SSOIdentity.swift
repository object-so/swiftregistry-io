import FluentKit
import Foundation

/// An IdP subject is bound to a local account only within its organization and issuer.
public final class SSOIdentity: Model, @unchecked Sendable {
    public static let schema = "sso_identities"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "issuer") public var issuer: String
    @Field(key: "subject") public var subject: String
    @Parent(key: "user_id") public var user: User
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?

    public init() {}
    public init(organizationID: UUID, issuer: String, subject: String, userID: UUID) {
        $organization.id = organizationID; self.issuer = issuer; self.subject = subject; $user.id = userID
    }
}

public struct CreateSSOIdentity: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(SSOIdentity.schema).id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("issuer", .string, .required).field("subject", .string, .required)
            .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
            .field("created_at", .datetime)
            .unique(on: "organization_id", "issuer", "subject").create()
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(SSOIdentity.schema).delete()
    }
}
