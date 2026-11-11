import Fluent
import Foundation
import RegistryCore
import SQLKit

enum PackageGrantKind: String, Codable, Sendable {
    case member, team
    case serviceAccount = "service-account"

    func subject(_ id: UUID) -> PackageGrantSubject {
        switch self {
        case .member: .member(id)
        case .team: .team(id)
        case .serviceAccount: .serviceAccount(id)
        }
    }
}

struct PackageGrantSummary: Codable, Sendable {
    let id: UUID
    let subjectType: PackageGrantKind
    let subjectID: UUID
    let permission: PackageAccessLevel

    init(_ grant: PackageGrant) throws {
        id = try grant.requireID(); permission = grant.permission
        guard let subject = grant.subject else { throw PackageAuthorizationError.unavailable }
        switch subject {
        case let .member(id): subjectType = .member; subjectID = id
        case let .team(id): subjectType = .team; subjectID = id
        case let .serviceAccount(id): subjectType = .serviceAccount; subjectID = id
        }
    }
}

struct PackageGrantSubjectSummary: Codable, Sendable {
    let subjectType: PackageGrantKind
    let subjectID: UUID
    let name: String
    let role: MembershipRole?
    let disabled: Bool
}

enum PackageGrantStoreError: Error { case notFound, invalidIdentifier }

extension FluentOrgStore {
    func packageGrantSubjects(org: UUID, caller: UUID) async throws -> [PackageGrantSubjectSummary] {
        try await database.transaction { tx in
            try await Self.authorizePackageAdministrator(tx, org: org, caller: caller, locking: true)
            let members = try await Membership.query(on: tx).filter(\.$organization.$id == org).with(\.$user).sort(\.$id).all()
            let teams = try await Team.query(on: tx).filter(\.$organization.$id == org).sort(\.$id).all()
            let accounts = try await ServiceAccount.query(on: tx).filter(\.$organization.$id == org).sort(\.$id).all()
            return try members.map { PackageGrantSubjectSummary(subjectType: .member, subjectID: try $0.requireID(),
                name: $0.user.name, role: $0.role, disabled: false) }
                + teams.map { PackageGrantSubjectSummary(subjectType: .team, subjectID: try $0.requireID(),
                    name: $0.name, role: nil, disabled: false) }
                + accounts.map { PackageGrantSubjectSummary(subjectType: .serviceAccount, subjectID: try $0.requireID(),
                    name: $0.name, role: nil, disabled: $0.disabledAt != nil) }
        }
    }

    func packageGrants(org: UUID, caller: UUID, scope: String, name: String) async throws -> [PackageGrantSummary] {
        try await database.transaction { tx in
            try await Self.authorizePackageAdministrator(tx, org: org, caller: caller, locking: true)
            let package = try await Self.grantPackage(tx, org: org, scope: scope, name: name, write: false)
            return try await PackageGrant.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$package.$id == package.requireID()).sort(\.$id).all().map(PackageGrantSummary.init)
        }
    }

    func setPackageGrant(org: UUID, caller: UUID, scope: String, name: String, subject: PackageGrantSubject,
                         permission: PackageAccessLevel) async throws -> PackageGrantSummary {
        try await database.transaction { tx in
            try await Self.authorizePackageAdministrator(tx, org: org, caller: caller, locking: true)
            let package = try await Self.grantPackage(tx, org: org, scope: scope, name: name, write: true)
            try await Self.lockGrantSubject(tx, org: org, subject: subject)
            let packageID = try package.requireID()
            let grant: PackageGrant
            let action: String
            if let existing = try await Self.grantQuery(tx, org: org, packageID: packageID, subject: subject).first() {
                guard existing.permission != permission else { return try PackageGrantSummary(existing) }
                existing.permission = permission; try await existing.update(on: tx)
                grant = existing; action = "package.grant.updated"
            } else {
                grant = PackageGrant(organizationID: org, scopeID: package.$scope.id, packageID: packageID,
                                     subject: subject, permission: permission)
                try await grant.create(on: tx); action = "package.grant.created"
            }
            let summary = try PackageGrantSummary(grant)
            try await recordAudit(on: tx, org: org, caller: caller, subject: packageID.uuidString, action: action,
                detail: "subjectType=\(summary.subjectType.rawValue);subjectID=\(summary.subjectID.uuidString);permission=\(permission.rawValue)")
            return summary
        }
    }

    func removePackageGrant(org: UUID, caller: UUID, scope: String, name: String, subject: PackageGrantSubject) async throws {
        try await database.transaction { tx in
            try await Self.authorizePackageAdministrator(tx, org: org, caller: caller, locking: true)
            let package = try await Self.grantPackage(tx, org: org, scope: scope, name: name, write: true)
            try await Self.lockGrantSubject(tx, org: org, subject: subject)
            let packageID = try package.requireID()
            guard let grant = try await Self.grantQuery(tx, org: org, packageID: packageID, subject: subject).first() else { return }
            let summary = try PackageGrantSummary(grant)
            try await grant.delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: packageID.uuidString, action: "package.grant.deleted",
                detail: "subjectType=\(summary.subjectType.rawValue);subjectID=\(summary.subjectID.uuidString);permission=\(summary.permission.rawValue)")
        }
    }

    private static func grantQuery(_ db: any Database, org: UUID, packageID: UUID,
                                   subject: PackageGrantSubject) -> QueryBuilder<PackageGrant> {
        let query = PackageGrant.query(on: db).filter(\.$organization.$id == org).filter(\.$package.$id == packageID)
        switch subject {
        case let .member(id): return query.filter(\.$membership.$id == id)
        case let .team(id): return query.filter(\.$team.$id == id)
        case let .serviceAccount(id): return query.filter(\.$serviceAccount.$id == id)
        }
    }

    private static func grantPackage(_ db: any Database, org: UUID, scope rawScope: String, name rawName: String,
                                     write: Bool) async throws -> Package {
        let scope: Scope, name: PackageName
        do { scope = try Scope(rawScope); name = try PackageName(rawName) }
        catch { throw PackageGrantStoreError.invalidIdentifier }
        let sql = try PublishJobs.sql(db)
        guard let namespace = try await PackageScope.query(on: db).filter(\.$organization.$id == org)
            .filter(\.$name == scope.value).first(),
              try await sql.raw("""
                SELECT id FROM scopes WHERE id = \(bind: namespace.requireID()) AND organization_id = \(bind: org)
                AND name = \(bind: scope.value) FOR SHARE
                """).first() != nil,
              let package = try await Package.query(on: db).filter(\.$scope.$id == namespace.requireID())
            .filter(\.$name == name.value).first() else { throw PackageGrantStoreError.notFound }
        // Serialize missing-row upserts per package; publishers hold SHARE on this parent.
        let mode: SQLQueryString = write ? "FOR UPDATE" : "FOR SHARE"
        guard try await sql.raw("""
            SELECT id FROM packages WHERE id = \(bind: package.requireID()) AND scope_id = \(bind: namespace.requireID())
            AND name = \(bind: name.value) \(mode)
            """).first() != nil else { throw PackageGrantStoreError.notFound }
        return package
    }

    private static func lockGrantSubject(_ db: any Database, org: UUID, subject: PackageGrantSubject) async throws {
        let sql = try PublishJobs.sql(db)
        let query: SQLQueryString
        switch subject {
        case let .member(id): query = "SELECT id FROM memberships WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR SHARE"
        case let .team(id): query = "SELECT id FROM teams WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR SHARE"
        case let .serviceAccount(id): query = "SELECT id FROM service_accounts WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR SHARE"
        }
        guard try await sql.raw(query).first() != nil else { throw PackageGrantStoreError.notFound }
    }
}
