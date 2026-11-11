import Fluent
import Foundation
import RegistryCore
import SQLKit

struct PackageBootstrapSummary: Codable, Sendable {
    let id: UUID
    let scope: String
    let name: String
    let visibility: PackageVisibility
}

enum PackageBootstrapError: Error { case invalidIdentifier, alreadyExists }

extension FluentOrgStore {
    func requirePackageAdministrator(org: UUID, caller: UUID) async throws {
        try await Self.authorizePackageAdministrator(database, org: org, caller: caller, locking: false)
    }

    func bootstrapPackage(org: UUID, caller: UUID, scope rawScope: String, name rawName: String,
                          visibility: PackageVisibility = .private) async throws -> PackageBootstrapSummary {
        try await database.transaction { tx in
            try await Self.authorizePackageAdministrator(tx, org: org, caller: caller, locking: true)
            let scope: Scope, name: PackageName
            do { scope = try Scope(rawScope); name = try PackageName(rawName) }
            catch { throw PackageBootstrapError.invalidIdentifier }
            guard !ReservedScope.isReserved(scope) else { throw OrgStoreError.reservedScope }
            let sql = try PublishJobs.sql(tx)
            try await sql.raw("SELECT id FROM organizations WHERE id = \(bind: org) FOR UPDATE").run()
            let existing = try await PackageScope.query(on: tx).filter(\.$name == scope.value).first()
            if let existing {
                guard existing.$organization.id == org else { throw OrgStoreError.scopeTaken }
                try await sql.raw("SELECT id FROM scopes WHERE id = \(bind: existing.requireID()) FOR SHARE").run()
                if try await Package.query(on: tx).filter(\.$scope.$id == existing.requireID())
                    .filter(\.$name == name.value).first() != nil { throw PackageBootstrapError.alreadyExists }
            }
            try await FluentPublishStore.checkEntitlement(on: tx, organizationID: org,
                isPrivate: visibility == .private, isNewPackage: true, incomingBytes: 0)
            let namespace: PackageScope
            if let existing { namespace = existing }
            else {
                namespace = PackageScope(organizationID: org, scope: scope)
                do { try await namespace.create(on: tx) }
                catch {
                    if FluentTokenStore.isUniqueViolation(error) { throw OrgStoreError.scopeTaken }
                    throw error
                }
            }
            let package = Package(scopeID: try namespace.requireID(), name: name, visibility: visibility)
            do { try await package.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw PackageBootstrapError.alreadyExists }
                throw error
            }
            // Creation never grants future access to existing members or credentials.
            try await recordAudit(on: tx, org: org, caller: caller, subject: "\(scope.value).\(name.value)",
                                  action: "package.created", detail: "visibility=\(visibility.rawValue)")
            return try PackageBootstrapSummary(id: package.requireID(), scope: scope.value, name: name.value, visibility: visibility)
        }
    }

    static func authorizePackageAdministrator(_ db: any Database, org: UUID, caller: UUID, locking: Bool) async throws {
        if locking {
            guard db.inTransaction else { throw PackageAuthorizationError.unavailable }
            let sql = try PublishJobs.sql(db)
            guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: caller) FOR KEY SHARE").first() != nil else {
                throw OrgStoreError.notFound
            }
            try await sql.raw("""
                SELECT user_id FROM memberships WHERE organization_id = \(bind: org) AND role = 'owner'
                ORDER BY user_id FOR SHARE
                """).run()
            try await sql.raw("""
                SELECT id FROM memberships WHERE organization_id = \(bind: org) AND user_id = \(bind: caller) FOR SHARE
                """).run()
        }
        guard let membership = try await Membership.query(on: db).filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller).first(), Permission.roleGrants(membership.role, .packageAdmin) else {
            throw OrgStoreError.notFound
        }
    }
}
