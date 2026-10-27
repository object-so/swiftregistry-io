import Fluent
import Foundation
import RegistryCore
import SQLKit

enum ReleaseLifecycleError: Error, Equatable {
    case notFound, invalidInput, transactionalSQLRequired
}

struct ReleaseLifecycleState: Codable, Equatable, Sendable {
    let scope: String
    let name: String
    let version: String
    let isYanked: Bool
}

/// State and its required audit commit together; artifact rows and bytes are untouched.
struct FluentReleaseLifecycleStore: Sendable {
    let database: any Database
    var clientIP: String? = nil

    func release(org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> ReleaseLifecycleState {
        try await database.transaction { tx in
            let (release, state) = try await lockedRelease(tx, org: org, caller: caller, scope: scope, name: name, version: version)
            return ReleaseLifecycleState(scope: state.scope, name: state.name, version: state.version, isYanked: release.isYanked)
        }
    }

    func setYanked(org: UUID, caller: UUID, scope: String, name: String, version: String, isYanked: Bool) async throws -> ReleaseLifecycleState {
        try await database.transaction { tx in
            let (release, state) = try await lockedRelease(tx, org: org, caller: caller, scope: scope, name: name, version: version)
            if release.isYanked != isYanked {
                guard let organization = try await Organization.find(org, on: tx),
                      let actor = try await User.find(caller, on: tx) else { throw ReleaseLifecycleError.notFound }
                release.isYanked = isYanked
                try await release.update(on: tx)
                let event = try AuditEvent(organizationID: org, organizationLabel: organization.slug,
                    actorID: caller, actorLabel: actor.email,
                    action: isYanked ? "package.release.yanked" : "package.release.unyanked",
                    subject: "\(state.scope)/\(state.name)@\(state.version)", outcome: .success)
                event.ip = clientIP
                try await event.create(on: tx)
            }
            return ReleaseLifecycleState(scope: state.scope, name: state.name, version: state.version, isYanked: release.isYanked)
        }
    }

    private func lockedRelease(_ tx: any Database, org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> (Release, ReleaseLifecycleState) {
        guard let sql = tx as? any SQLDatabase else { throw ReleaseLifecycleError.transactionalSQLRequired }
        do { _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller) }
        catch OrgStoreError.notFound { throw ReleaseLifecycleError.notFound }
        let canonicalScope: Scope
        let canonicalName: PackageName
        let canonicalVersion: SemanticVersion
        do {
            canonicalScope = try Scope(scope)
            canonicalName = try PackageName(name)
            canonicalVersion = try SemanticVersion(version)
        } catch { throw ReleaseLifecycleError.invalidInput }
        struct Row: Decodable { let id: UUID }
        let row = try await sql.raw("""
            SELECT releases.id FROM releases
            JOIN packages ON releases.package_id = packages.id
            JOIN scopes ON packages.scope_id = scopes.id
            WHERE scopes.organization_id = \(bind: org)
              AND scopes.name = \(bind: canonicalScope.value)
              AND packages.name = \(bind: canonicalName.value)
              AND releases.version = \(bind: canonicalVersion.precedenceDescription)
            FOR UPDATE OF releases, packages, scopes
            """).first(decoding: Row.self)
        guard let row, let release = try await Release.find(row.id, on: tx) else { throw ReleaseLifecycleError.notFound }
        let state = ReleaseLifecycleState(scope: canonicalScope.value, name: canonicalName.value,
            version: canonicalVersion.precedenceDescription, isYanked: release.isYanked)
        return (release, state)
    }
}
