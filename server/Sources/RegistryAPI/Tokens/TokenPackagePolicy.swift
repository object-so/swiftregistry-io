import Fluent
import Foundation
import RegistryCore
import SQLKit

enum TokenPackagePolicy {
    static func store(_ packages: [TokenPackageCapability], for token: Token,
                      issuer: PackagePrincipal? = nil, on db: any Database) async throws {
        guard db.inTransaction, let sql = db as? any SQLDatabase else { throw TokenStoreConfigurationError.transactionalSQLRequired }
        guard let org = token.$organization.id, packages.count <= 128,
              Set(packages.map(\.packageID)).count == packages.count,
              packages.allSatisfy({ Permission.tokenGrants(token.scopes, $0.permission.scope) }) else {
            throw TokenStoreError.invalidCapabilities
        }
        guard !packages.isEmpty else { return }
        let selected = packages.sorted { $0.packageID.uuidString < $1.packageID.uuidString }
        for cap in selected {
            guard let row = try await sql.raw("""
                SELECT p.scope_id FROM packages p JOIN scopes s ON s.id = p.scope_id
                WHERE p.id = \(bind: cap.packageID) AND s.organization_id = \(bind: org)
                FOR SHARE OF s, p
                """).first() else { throw TokenStoreError.invalidCapabilities }
            let scope = try row.decode(column: "scope_id", as: UUID.self)
            if let issuer {
                guard try await PackageAuthorization(database: db).allows(issuer, packageID: cap.packageID,
                                                                          required: cap.permission.scope) else {
                    throw TokenStoreError.invalidCapabilities
                }
            }
            try await TokenPackageAccess(organizationID: org, scopeID: scope, packageID: cap.packageID,
                                         tokenID: token.requireID(), permission: cap.permission).create(on: db)
        }
    }

    static func list(tokenIDs: [UUID], org: UUID, on db: any Database) async throws -> [UUID: [TokenPackageCapability]] {
        guard !tokenIDs.isEmpty else { return [:] }
        let rows = try await TokenPackageAccess.query(on: db).filter(\.$organization.$id == org)
            .filter(\.$token.$id ~~ tokenIDs).sort(\.$package.$id).all()
        return Dictionary(grouping: rows, by: { $0.$token.id }).mapValues { values in
            values.map { TokenPackageCapability(packageID: $0.$package.id, permission: $0.permission) }
        }
    }
}
