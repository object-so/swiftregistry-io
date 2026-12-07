import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

enum PublishAuthorization {
    static func package(_ coordinates: PublishCoordinates, identity: PublishIdentity, on db: any Database,
                        locking: Bool = false) async throws -> Package {
        let path = "/\(coordinates.scope.value)/\(coordinates.name.value)/\(coordinates.version.precedenceDescription)"
        guard let org = identity.organizationID else { throw PublishStoreError.organizationRequired }
        if let credentialID = identity.trustedPublishingCredentialID {
            guard identity.userID == nil, identity.tokenID == nil, identity.serviceAccountID == nil,
                  identity.serviceCredentialID == nil, identity.scopes.isEmpty else { throw unauthorized(path) }
            if locking {
                guard db.inTransaction else { throw PackageAuthorizationError.unavailable }
                guard try await PublishJobs.sql(db).raw("SELECT id FROM organizations WHERE id = \(bind: org) FOR UPDATE").first() != nil
                else { throw unauthorized(path) }
            }
            let trusted: TrustedPublishCredentials.Authorized
            do {
                trusted = try await TrustedPublishCredentials.authorize(credentialID, scope: coordinates.scope,
                    name: coordinates.name, version: coordinates.version, on: db)
            } catch TrustedPublishCredentials.Failure.invalidCredential { throw PublishStoreError.scopeForbidden }
            guard trusted.organizationID == org, let package = try await Package.find(trusted.packageID, on: db) else {
                throw PublishStoreError.scopeForbidden
            }
            return package
        }
        guard let principal = identity.packagePrincipal else { throw unauthorized(path) }
        guard Permission.tokenGrants(identity.scopes, .packagePublish) else { throw PublishStoreError.scopeForbidden }
        try await credential(identity, on: db, path: path)
        guard let scope = try await FluentPublishStore.authorize(coordinates, identity: identity, on: db),
              let package = try await Package.query(on: db).filter(\.$scope.$id == scope.requireID())
            .filter(\.$name == coordinates.name.value).first() else { throw PublishStoreError.scopeForbidden }
        let scopeID = try scope.requireID(), packageID = try package.requireID()
        if locking {
            try await lockRows(identity, scopeID: scopeID, packageID: packageID, on: db, path: path)
            try await credential(identity, on: db, path: path)
        }
        guard try await PackageAuthorization(database: db).allows(principal, packageID: packageID, required: .packagePublish),
              let current = try await Package.find(packageID, on: db), current.$scope.id == scopeID,
              current.name == coordinates.name.value,
              let currentScope = try await PackageScope.find(scopeID, on: db),
              currentScope.$organization.id == org, currentScope.name == coordinates.scope.value else {
            throw PublishStoreError.scopeForbidden
        }
        return current
    }

    private static func credential(_ identity: PublishIdentity, on db: any Database, path: String) async throws {
        guard let org = identity.organizationID else { throw unauthorized(path) }
        let now = Date()
        if let id = identity.tokenID, identity.serviceAccountID == nil, identity.serviceCredentialID == nil {
            guard let token = try await Token.query(on: db).filter(\.$id == id).filter(\.$organization.$id == org).first(),
                  token.revokedAt == nil, token.expiresAt.map({ $0 > now }) ?? true,
                  token.$user.id == identity.userID else { throw unauthorized(path) }
            guard Permission.tokenGrants(token.scopes, .packagePublish) else { throw PublishStoreError.scopeForbidden }
        } else if let id = identity.serviceCredentialID, let accountID = identity.serviceAccountID,
                  identity.tokenID == nil, identity.userID == nil {
            guard let credential = try await ServiceAccountCredential.query(on: db).filter(\.$id == id)
                .filter(\.$organization.$id == org).with(\.$serviceAccount).first(),
                  credential.$serviceAccount.id == accountID, credential.serviceAccount.$organization.id == org,
                  credential.serviceAccount.disabledAt == nil, credential.revokedAt == nil,
                  credential.createdAt <= now, credential.expiresAt > now else { throw unauthorized(path) }
            guard Permission.tokenGrants(credential.scopes, .packagePublish) else { throw PublishStoreError.scopeForbidden }
        } else { throw unauthorized(path) }
    }

    /// User -> owners -> scope/package -> credential parents -> membership/teams -> grants/caps.
    /// Owner writes use the same ordered owner rows; parent locks also protect cascade deletion.
    private static func lockRows(_ identity: PublishIdentity, scopeID: UUID, packageID: UUID,
                                 on db: any Database, path: String) async throws {
        guard db.inTransaction, let org = identity.organizationID else { throw PackageAuthorizationError.unavailable }
        let sql = try PublishJobs.sql(db)
        if let userID = identity.userID {
            guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: userID) FOR KEY SHARE").first() != nil else {
                throw unauthorized(path)
            }
        }
        try await sql.raw("""
            SELECT user_id FROM memberships WHERE organization_id = \(bind: org) AND role = 'owner'
            ORDER BY user_id FOR SHARE
            """).run()
        guard try await sql.raw("SELECT id FROM scopes WHERE id = \(bind: scopeID) AND organization_id = \(bind: org) FOR SHARE").first() != nil,
              try await sql.raw("SELECT id FROM packages WHERE id = \(bind: packageID) AND scope_id = \(bind: scopeID) FOR SHARE").first() != nil else {
            throw PublishStoreError.scopeForbidden
        }
        if let id = identity.tokenID {
            try await sql.raw("SELECT id FROM tokens WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR SHARE").run()
        } else if let id = identity.serviceCredentialID, let accountID = identity.serviceAccountID {
            try await sql.raw("SELECT id FROM service_accounts WHERE id = \(bind: accountID) AND organization_id = \(bind: org) FOR SHARE").run()
            try await sql.raw("SELECT id FROM service_account_credentials WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR SHARE").run()
        }
        if let userID = identity.userID {
            guard let row = try await sql.raw("""
                SELECT id FROM memberships WHERE user_id = \(bind: userID) AND organization_id = \(bind: org) FOR SHARE
                """).first() else { throw PublishStoreError.scopeForbidden }
            let membershipID = try row.decode(column: "id", as: UUID.self)
            try await sql.raw("""
                SELECT t.id FROM teams t WHERE t.organization_id = \(bind: org) AND EXISTS (
                    SELECT 1 FROM team_memberships tm JOIN package_grants g ON g.team_id = tm.team_id
                    WHERE tm.membership_id = \(bind: membershipID) AND tm.organization_id = t.organization_id
                    AND tm.team_id = t.id AND g.package_id = \(bind: packageID)
                ) ORDER BY t.id FOR SHARE
                """).run()
            try await sql.raw("""
                SELECT tm.id FROM team_memberships tm WHERE tm.organization_id = \(bind: org)
                AND tm.membership_id = \(bind: membershipID) AND EXISTS (
                    SELECT 1 FROM package_grants g WHERE g.team_id = tm.team_id AND g.package_id = \(bind: packageID)
                ) ORDER BY tm.id FOR SHARE
                """).run()
        }
        try await sql.raw("""
            SELECT id FROM package_grants WHERE organization_id = \(bind: org) AND package_id = \(bind: packageID)
            ORDER BY id FOR SHARE
            """).run()
        if let id = identity.tokenID {
            try await sql.raw("""
                SELECT id FROM token_package_access WHERE organization_id = \(bind: org)
                AND token_id = \(bind: id) AND package_id = \(bind: packageID) ORDER BY id FOR SHARE
                """).run()
        } else if let id = identity.serviceCredentialID {
            try await sql.raw("""
                SELECT id FROM service_credential_package_access WHERE organization_id = \(bind: org)
                AND credential_id = \(bind: id) AND package_id = \(bind: packageID) ORDER BY id FOR SHARE
                """).run()
        }
    }

    private static func unauthorized(_ path: String) -> RegistryAbort {
        RegistryAbort(.unauthorized(detail: "유효한 레지스트리 토큰이 필요합니다.", instance: path))
    }
}
