import FluentKit
import Foundation

public final class Team: Model, @unchecked Sendable {
    public static let schema = "teams"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    @Field(key: "name")
    public var name: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    public init(id: UUID? = nil, organizationID: UUID, name: String) throws {
        guard !name.isEmpty, name.unicodeScalars.count <= 100,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.union(.newlines).contains($0) }) else {
            throw TeamError.invalidName
        }
        self.id = id
        self.$organization.id = organizationID
        self.name = name
    }
}

public enum TeamError: Error, Equatable, Sendable {
    case invalidName
}

public final class TeamMembership: Model, @unchecked Sendable {
    public static let schema = "team_memberships"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    @Parent(key: "team_id")
    public var team: Team

    // Bind to this incarnation of organization membership, so leaving and rejoining cannot restore access.
    @Parent(key: "membership_id")
    public var membership: Membership

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    public init() {}

    public init(id: UUID? = nil, organizationID: UUID, teamID: UUID, membershipID: UUID) {
        self.id = id
        self.$organization.id = organizationID
        self.$team.id = teamID
        self.$membership.id = membershipID
    }
}
