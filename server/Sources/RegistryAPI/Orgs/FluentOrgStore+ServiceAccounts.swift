import Fluent
import Foundation
import RegistryCore
import SQLKit

struct ServicePackageCapability: Codable, Sendable {
    let packageID: UUID
    let permission: PackageAccessLevel
}

struct ServiceAccountSummary: Codable, Sendable {
    let id: UUID
    let name: String
    let disabled: Bool
    let createdBy: UUID?
    let createdAt: String?
    init(_ account: ServiceAccount) throws {
        id = try account.requireID(); name = account.name; disabled = account.disabledAt != nil
        createdBy = account.$creator.id; createdAt = TokenController.iso8601(account.createdAt)
    }
}

struct ServiceCredentialSummary: Codable, Sendable {
    let id: UUID
    let serviceAccountID: UUID
    let scopes: [TokenScope]
    let packages: [ServicePackageCapability]
    let hasSuccessor: Bool
    let issuedBy: UUID?
    let createdAt: String?
    let expiresAt: String?
    let revokedAt: String?
    let lastUsedAt: String?
    let lastUsedIP: String?

    init(_ credential: ServiceAccountCredential, packages: [ServicePackageCapability], hasSuccessor: Bool = false) throws {
        id = try credential.requireID(); serviceAccountID = credential.$serviceAccount.id
        scopes = credential.scopes; self.packages = packages; self.hasSuccessor = hasSuccessor; issuedBy = credential.$issuer.id
        createdAt = TokenController.iso8601(credential.createdAt); expiresAt = TokenController.iso8601(credential.expiresAt)
        revokedAt = TokenController.iso8601(credential.revokedAt); lastUsedAt = TokenController.iso8601(credential.lastUsedAt)
        lastUsedIP = credential.lastUsedIP
    }
}

enum ServiceManagementError: Error { case notFound, conflict, invalidCapabilities, scopeExpansion }

extension FluentOrgStore {
    func requireServiceOwner(org: UUID, caller: UUID) async throws {
        guard try await Membership.query(on: database).filter(\.$organization.$id == org)
            .filter(\.$user.$id == caller).filter(\.$role == .owner).first() != nil else { throw OrgStoreError.notFound }
    }

    func serviceAccounts(org: UUID, caller: UUID) async throws -> [ServiceAccountSummary] {
        try await database.transaction { tx in
            try await Self.authorizeServiceOwner(tx, org: org, caller: caller)
            return try await ServiceAccount.query(on: tx).filter(\.$organization.$id == org).sort(\.$name).sort(\.$id)
                .all().map(ServiceAccountSummary.init)
        }
    }

    func createServiceAccount(org: UUID, caller: UUID, name: String) async throws -> ServiceAccountSummary {
        try await database.transaction { tx in
            try await Self.authorizeServiceOwner(tx, org: org, caller: caller)
            let account = try ServiceAccount(organizationID: org, name: name, createdBy: caller)
            do { try await account.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw ServiceManagementError.conflict }
                throw error
            }
            try await recordAudit(on: tx, org: org, caller: caller, subject: account.requireID().uuidString,
                                  action: "service-account.created")
            return try ServiceAccountSummary(account)
        }
    }

    func updateServiceAccount(org: UUID, caller: UUID, id: UUID, name: String?, disabled: Bool?) async throws -> ServiceAccountSummary {
        try await database.transaction { tx in
            try await Self.authorizeServiceOwner(tx, org: org, caller: caller)
            let account = try await Self.lockedServiceAccount(tx, org: org, id: id)
            if let name { _ = try ServiceAccount(organizationID: org, name: name) }
            let changedName = name.map { $0 != account.name } ?? false
            let changedState = disabled.map { $0 != (account.disabledAt != nil) } ?? false
            if changedName || changedState {
                if let name { account.name = name }
                if changedState, let disabled { account.disabledAt = disabled ? Date() : nil }
                do { try await account.update(on: tx) }
                catch {
                    if FluentTokenStore.isUniqueViolation(error) { throw ServiceManagementError.conflict }
                    throw error
                }
                if account.disabledAt != nil {
                    try await Self.cancelServiceJobs(tx, org: org, accountID: id, credentialID: nil)
                }
                try await recordAudit(on: tx, org: org, caller: caller, subject: id.uuidString,
                    action: "service-account.updated", detail: "disabled=\(account.disabledAt != nil)")
            }
            return try ServiceAccountSummary(account)
        }
    }

    func serviceCredentials(org: UUID, caller: UUID, accountID: UUID) async throws -> [ServiceCredentialSummary] {
        try await database.transaction { tx in
            try await Self.authorizeServiceOwner(tx, org: org, caller: caller)
            _ = try await Self.lockedServiceAccount(tx, org: org, id: accountID)
            let credentials = try await ServiceAccountCredential.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$serviceAccount.$id == accountID).sort(\.$createdAt, .descending).sort(\.$id).all()
            let rows = try await ServiceCredentialPackageAccess.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$credential.$id ~~ credentials.compactMap(\.id)).sort(\.$package.$id).all()
            let caps = Dictionary(grouping: rows, by: { $0.$credential.id })
            let rotated = Set(try await AuditEvent.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$action == "service-credential.rotated")
                .filter(\.$subject ~~ credentials.compactMap(\.id).map(\.uuidString)).all().map(\.subject))
            return try credentials.map { credential in
                let id = try credential.requireID()
                let packages = (caps[id] ?? []).map {
                    ServicePackageCapability(packageID: $0.$package.id, permission: $0.permission)
                }
                return try ServiceCredentialSummary(credential, packages: packages, hasSuccessor: rotated.contains(id.uuidString))
            }
        }
    }

    func issueServiceCredential(org: UUID, caller: UUID, accountID: UUID, tokenHash: String, scopes: [TokenScope],
                                packages: [ServicePackageCapability], expiresAt: Date?) async throws -> ServiceCredentialSummary {
        try await database.transaction { tx in
            try await Self.authorizeServiceOwner(tx, org: org, caller: caller)
            let account = try await Self.lockedServiceAccount(tx, org: org, id: accountID)
            guard account.disabledAt == nil else { throw ServiceManagementError.conflict }
            let credential = try ServiceAccountCredential(organizationID: org, serviceAccountID: accountID, issuedBy: caller,
                tokenHash: tokenHash, scopes: scopes, expiresAt: expiresAt)
            let resources = try await Self.validateServiceCapabilities(tx, org: org, accountID: accountID,
                scopes: credential.scopes, packages: packages)
            try await credential.create(on: tx)
            try await Self.createServiceCapabilities(tx, org: org, credentialID: credential.requireID(), resources: resources)
            try await recordAudit(on: tx, org: org, caller: caller, subject: credential.requireID().uuidString,
                action: "service-credential.issued", detail: "serviceAccountID=\(accountID.uuidString);packageCount=\(resources.count)")
            return try ServiceCredentialSummary(credential, packages: packages)
        }
    }

    func rotateServiceCredential(org: UUID, caller: UUID, accountID: UUID, credentialID: UUID, tokenHash: String,
                                 scopes: [TokenScope]?, packages: [ServicePackageCapability]?, expiresAt: Date?,
                                 overlapSeconds: Int) async throws -> ServiceCredentialSummary {
        try await database.transaction { tx in
            try await Self.authorizeServiceOwner(tx, org: org, caller: caller)
            let account = try await Self.lockedServiceAccount(tx, org: org, id: accountID)
            let old = try await Self.lockedServiceCredential(tx, org: org, accountID: accountID, id: credentialID)
            let now = Date()
            guard account.disabledAt == nil, old.revokedAt == nil, old.createdAt <= now, old.expiresAt > now,
                  overlapSeconds >= 0, Double(overlapSeconds) <= ServiceCredentialPolicy.maximumOverlap,
                  try await AuditEvent.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$action == "service-credential.rotated").filter(\.$subject == credentialID.uuidString).first() == nil else {
                throw ServiceManagementError.conflict
            }
            let oldPackages = try await Self.serviceCapabilities(tx, credentialID: credentialID)
            let selected = packages ?? oldPackages, selectedScopes = scopes ?? old.scopes
            guard selectedScopes.allSatisfy({ Permission.tokenGrants(old.scopes, $0) }),
                  selected.allSatisfy({ requested in oldPackages.contains {
                      $0.packageID == requested.packageID && $0.permission.includes(requested.permission)
                  } }) else { throw ServiceManagementError.scopeExpansion }
            let credential = try ServiceAccountCredential(organizationID: org, serviceAccountID: accountID, issuedBy: caller,
                tokenHash: tokenHash, scopes: selectedScopes, issuedAt: now, expiresAt: expiresAt)
            let resources = try await Self.validateServiceCapabilities(tx, org: org, accountID: accountID,
                scopes: credential.scopes, packages: selected)
            try await credential.create(on: tx)
            try await Self.createServiceCapabilities(tx, org: org, credentialID: credential.requireID(), resources: resources)
            if overlapSeconds == 0 {
                old.revokedAt = now
                try await Self.cancelServiceJobs(tx, org: org, accountID: accountID, credentialID: credentialID)
            } else { old.expiresAt = min(old.expiresAt, now.addingTimeInterval(Double(overlapSeconds))) }
            try await old.update(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: credentialID.uuidString,
                action: "service-credential.rotated",
                detail: "serviceAccountID=\(accountID.uuidString);successorID=\(try credential.requireID().uuidString);overlapSeconds=\(overlapSeconds)")
            return try ServiceCredentialSummary(credential, packages: selected)
        }
    }

    func revokeServiceCredential(org: UUID, caller: UUID, accountID: UUID, credentialID: UUID) async throws {
        try await database.transaction { tx in
            try await Self.authorizeServiceOwner(tx, org: org, caller: caller)
            _ = try await Self.lockedServiceAccount(tx, org: org, id: accountID)
            let credential = try await Self.lockedServiceCredential(tx, org: org, accountID: accountID, id: credentialID)
            try await Self.cancelServiceJobs(tx, org: org, accountID: accountID, credentialID: credentialID)
            guard credential.revokedAt == nil else { return }
            credential.revokedAt = Date(); try await credential.update(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: credentialID.uuidString,
                action: "service-credential.revoked", detail: "serviceAccountID=\(accountID.uuidString)")
        }
    }

    private static func authorizeServiceOwner(_ db: any Database, org: UUID, caller: UUID) async throws {
        try await PublishJobs.lock(db)
        guard try await PublishJobs.sql(db).raw("SELECT id FROM users WHERE id = \(bind: caller) FOR KEY SHARE").first() != nil else {
            throw OrgStoreError.notFound
        }
        _ = try await authorizeOwnerLocked(db, org: org, caller: caller)
    }

    private static func lockedServiceAccount(_ db: any Database, org: UUID, id: UUID) async throws -> ServiceAccount {
        guard try await PublishJobs.sql(db).raw("SELECT id FROM service_accounts WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR UPDATE").first() != nil,
              let account = try await ServiceAccount.find(id, on: db) else { throw ServiceManagementError.notFound }
        return account
    }

    private static func lockedServiceCredential(_ db: any Database, org: UUID, accountID: UUID, id: UUID) async throws -> ServiceAccountCredential {
        guard try await PublishJobs.sql(db).raw("""
            SELECT id FROM service_account_credentials WHERE id = \(bind: id) AND organization_id = \(bind: org)
            AND service_account_id = \(bind: accountID) FOR UPDATE
            """).first() != nil, let credential = try await ServiceAccountCredential.find(id, on: db) else { throw ServiceManagementError.notFound }
        return credential
    }

    private static func serviceCapabilities(_ db: any Database, credentialID: UUID) async throws -> [ServicePackageCapability] {
        try await ServiceCredentialPackageAccess.query(on: db).filter(\.$credential.$id == credentialID).sort(\.$package.$id).all()
            .map { ServicePackageCapability(packageID: $0.$package.id, permission: $0.permission) }
    }

    private static func validateServiceCapabilities(_ db: any Database, org: UUID, accountID: UUID, scopes: [TokenScope],
                                                    packages: [ServicePackageCapability]) async throws -> [(UUID, UUID, PackageAccessLevel)] {
        guard !packages.isEmpty, Set(packages.map(\.packageID)).count == packages.count else { throw ServiceManagementError.invalidCapabilities }
        let ids = packages.map(\.packageID)
        let storedPackages = try await Package.query(on: db).filter(\.$id ~~ ids).with(\.$scope).all()
        let packageByID = Dictionary(uniqueKeysWithValues: try storedPackages.map { (try $0.requireID(), $0) })
        let grants = try await PackageGrant.query(on: db).filter(\.$organization.$id == org)
            .filter(\.$serviceAccount.$id == accountID).filter(\.$package.$id ~~ ids).all()
        let grantsByPackage = Dictionary(uniqueKeysWithValues: grants.map { ($0.$package.id, $0.permission) })
        var result: [(UUID, UUID, PackageAccessLevel)] = []
        for cap in packages.sorted(by: { $0.packageID.uuidString < $1.packageID.uuidString }) {
            guard Permission.tokenGrants(scopes, cap.permission.scope),
                  let package = packageByID[cap.packageID], package.scope.$organization.id == org,
                  grantsByPackage[cap.packageID]?.includes(cap.permission) == true else {
                throw ServiceManagementError.invalidCapabilities
            }
            result.append((cap.packageID, package.$scope.id, cap.permission))
        }
        return result
    }

    private static func createServiceCapabilities(_ db: any Database, org: UUID, credentialID: UUID,
                                                 resources: [(UUID, UUID, PackageAccessLevel)]) async throws {
        for (packageID, scopeID, permission) in resources {
            try await ServiceCredentialPackageAccess(organizationID: org, scopeID: scopeID, packageID: packageID,
                credentialID: credentialID, permission: permission).create(on: db)
        }
    }

    private static func cancelServiceJobs(_ db: any Database, org: UUID, accountID: UUID, credentialID: UUID?) async throws {
        let field: SQLQueryString = credentialID == nil
            ? "lower(CAST(input_json AS jsonb)->>'serviceAccountID')"
            : "lower(CAST(input_json AS jsonb)->>'serviceCredentialID')"
        let id = credentialID ?? accountID
        try await PublishJobs.sql(db).raw("""
            UPDATE publish_jobs SET state = 'canceled', lease = NULL, updated_at = now()
            WHERE organization_id = \(bind: org) AND state = 'queued' AND \(field) = \(bind: id.uuidString.lowercased())
            """).run()
    }
}
