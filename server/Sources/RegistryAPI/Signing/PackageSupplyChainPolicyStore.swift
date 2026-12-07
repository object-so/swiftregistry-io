import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct PackageSupplyChainPolicyStore {
    struct Settings: Content, Equatable {
        let mode: ReleaseSupplyChainPolicy.Mode
        let maxAgeSeconds: Int
        let rejectAdvisories: Bool
        let prohibitedLicenses: [String]
        let allowExternalOSV: Bool?

        init(mode: ReleaseSupplyChainPolicy.Mode, maxAgeSeconds: Int, rejectAdvisories: Bool,
             prohibitedLicenses: [String], allowExternalOSV: Bool? = nil) {
            self.mode = mode
            self.maxAgeSeconds = maxAgeSeconds
            self.rejectAdvisories = rejectAdvisories
            self.prohibitedLicenses = prohibitedLicenses
            self.allowExternalOSV = allowExternalOSV
        }

        func validated() throws -> Self {
            let licenses = Set(prohibitedLicenses)
            guard (1...Int(Int32.max)).contains(maxAgeSeconds), prohibitedLicenses.count <= 1000,
                  licenses.count == prohibitedLicenses.count else { throw SigningStoreError.invalidInput }
            do {
                guard try CycloneDXSchema.recognizesLicenses(licenses) else { throw SigningStoreError.invalidInput }
            } catch CycloneDXSchema.Failure.unavailable { throw Abort(.serviceUnavailable) }
            return .init(mode: mode, maxAgeSeconds: maxAgeSeconds, rejectAdvisories: rejectAdvisories,
                         prohibitedLicenses: licenses.sorted(), allowExternalOSV: allowExternalOSV ?? false)
        }
    }

    struct Response: Content {
        let policy: Settings?

        enum CodingKeys: CodingKey { case policy }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(policy, forKey: .policy)
        }
    }

    private struct Change: Encodable {
        let previous: Settings?
        let current: Settings?
    }

    let database: any Database
    let clientIP: String?

    static func settings(package: UUID, on sql: any SQLDatabase) async throws -> Settings? {
        try await sql.raw("""
            SELECT mode, max_age_seconds AS "maxAgeSeconds", reject_advisories AS "rejectAdvisories",
                   prohibited_licenses AS "prohibitedLicenses", allow_external_osv AS "allowExternalOSV"
            FROM package_supply_chain_policies WHERE package_id = \(bind: package)
            """).first(decoding: Settings.self)
    }

    func read(org: UUID, caller: UUID, scope: String, name: String) async throws -> Response {
        try await database.transaction { tx in
            try await FluentSigningStore.authorize(tx, org: org, caller: caller)
            let package = try await FluentSigningStore.package(tx, org: org, caller: caller, scope: scope, name: name)
            return try await Response(policy: Self.settings(package: package.requireID(), on: PublishJobs.sql(tx)))
        }
    }

    func replace(org: UUID, caller: UUID, scope: String, name: String, input: Settings?) async throws -> Response {
        try await database.transaction { tx in
            let sql = try PublishJobs.sql(tx)
            guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: caller) FOR KEY SHARE").first() != nil
            else { throw SigningStoreError.notFound }
            try await FluentSigningStore.authorize(tx, org: org, caller: caller, write: true)
            let package = try await FluentSigningStore.package(tx, org: org, caller: caller, scope: scope, name: name)
            let orgScope = package.$scope.id, packageID = try package.requireID()
            guard try await sql.raw("""
                SELECT id FROM scopes WHERE id = \(bind: orgScope) AND organization_id = \(bind: org) FOR SHARE
                """).first() != nil,
                  try await sql.raw("""
                      SELECT id FROM packages WHERE id = \(bind: packageID) AND scope_id = \(bind: orgScope) FOR UPDATE
                      """).first() != nil else { throw SigningStoreError.notFound }
            let next = try input?.validated()
            let previous = try await Self.settings(package: packageID, on: sql)
            guard previous != next else { return Response(policy: next) }
            if let next {
                try await sql.raw("""
                    INSERT INTO package_supply_chain_policies (package_id, mode, max_age_seconds, reject_advisories, prohibited_licenses, allow_external_osv)
                    VALUES (\(bind: packageID), \(bind: next.mode.rawValue), \(bind: next.maxAgeSeconds), \(bind: next.rejectAdvisories),
                            \(bind: next.prohibitedLicenses), \(bind: next.allowExternalOSV ?? false))
                    ON CONFLICT (package_id) DO UPDATE SET mode = EXCLUDED.mode, max_age_seconds = EXCLUDED.max_age_seconds,
                        reject_advisories = EXCLUDED.reject_advisories, prohibited_licenses = EXCLUDED.prohibited_licenses,
                        allow_external_osv = EXCLUDED.allow_external_osv
                    """).run()
            } else {
                try await sql.raw("DELETE FROM package_supply_chain_policies WHERE package_id = \(bind: packageID)").run()
            }
            let action = next == nil ? "supply_chain.policy.deleted" : "supply_chain.policy.updated"
            let detail = String(decoding: try JSONEncoder().encode(Change(previous: previous, current: next)), as: UTF8.self)
            try await FluentOrgStore(database: tx, clientIP: clientIP).recordAudit(on: tx, org: org, caller: caller,
                subject: packageID.uuidString, action: action, detail: detail)
            return Response(policy: next)
        }
    }
}
