import FluentKit
import Foundation

public enum PackageGrantSubject: Equatable, Sendable {
    case member(UUID), team(UUID), serviceAccount(UUID)
}

public final class PackageGrant: Model, @unchecked Sendable {
    public static let schema = "package_grants"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Parent(key: "scope_id") public var scope: PackageScope
    @Parent(key: "package_id") public var package: Package
    @OptionalParent(key: "membership_id") public var membership: Membership?
    @OptionalParent(key: "team_id") public var team: Team?
    @OptionalParent(key: "service_account_id") public var serviceAccount: ServiceAccount?
    @Field(key: "permission") public var permission: PackageAccessLevel
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?

    public init() {}
    public init(id: UUID? = nil, organizationID: UUID, scopeID: UUID, packageID: UUID,
                subject: PackageGrantSubject, permission: PackageAccessLevel) {
        self.id = id; self.$organization.id = organizationID; self.$scope.id = scopeID; self.$package.id = packageID
        self.permission = permission
        self.$membership.id = nil; self.$team.id = nil; self.$serviceAccount.id = nil
        switch subject {
        case let .member(id): self.$membership.id = id
        case let .team(id): self.$team.id = id
        case let .serviceAccount(id): self.$serviceAccount.id = id
        }
    }

    public var subject: PackageGrantSubject? {
        let ids = [$membership.id, $team.id, $serviceAccount.id]
        guard ids.compactMap({ $0 }).count == 1 else { return nil }
        if let id = $membership.id { return .member(id) }
        if let id = $team.id { return .team(id) }
        return $serviceAccount.id.map(PackageGrantSubject.serviceAccount)
    }
}

public final class TokenPackageAccess: Model, @unchecked Sendable {
    public static let schema = "token_package_access"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Parent(key: "scope_id") public var scope: PackageScope
    @Parent(key: "package_id") public var package: Package
    @Parent(key: "token_id") public var token: Token
    @Field(key: "permission") public var permission: PackageAccessLevel

    public init() {}
    public init(organizationID: UUID, scopeID: UUID, packageID: UUID, tokenID: UUID, permission: PackageAccessLevel) {
        self.$organization.id = organizationID; self.$scope.id = scopeID; self.$package.id = packageID; self.$token.id = tokenID
        self.permission = permission
    }
}

public final class ServiceCredentialPackageAccess: Model, @unchecked Sendable {
    public static let schema = "service_credential_package_access"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Parent(key: "scope_id") public var scope: PackageScope
    @Parent(key: "package_id") public var package: Package
    @Parent(key: "credential_id") public var credential: ServiceAccountCredential
    @Field(key: "permission") public var permission: PackageAccessLevel

    public init() {}
    public init(organizationID: UUID, scopeID: UUID, packageID: UUID, credentialID: UUID, permission: PackageAccessLevel) {
        self.$organization.id = organizationID; self.$scope.id = scopeID; self.$package.id = packageID; self.$credential.id = credentialID
        self.permission = permission
    }
}
