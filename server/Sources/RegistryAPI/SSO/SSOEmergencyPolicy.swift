import Fluent
import Foundation
import RegistryCore
import SQLKit

enum SSOEmergencyPolicy {
    static func requiresEmergencyMethods(_ user: UUID, on db: any Database) async throws -> Bool {
        let owned = try await Membership.query(on: db).filter(\.$user.$id == user).filter(\.$role == .owner).all().map { $0.$organization.id }
        guard !owned.isEmpty else { return false }
        return try await OrganizationSSO.query(on: db).filter(\.$organization.$id ~~ owned).filter(\.$enabled == true).filter(\.$enforced == true).count() > 0
    }
    static func owners(_ org: UUID, on db: any Database) async throws -> Set<UUID> {
        Set(try await Membership.query(on: db).filter(\.$organization.$id == org)
            .filter(\.$role == .owner).all().map { $0.$user.id })
    }

    static func lockAccounts(_ org: UUID, caller: UUID, adding: UUID? = nil, on db: any Database) async throws -> Set<UUID> {
        let snapshot = try await owners(org, on: db)
        guard snapshot.contains(caller) else { throw OrgStoreError.notFound }
        let sql = try PublishJobs.sql(db)
        let users = snapshot.union(adding.map { [$0] } ?? [])
        // Lock before memberships; NO KEY UPDATE also permits audit actor foreign-key checks.
        for user in users.sorted(by: { $0.uuidString < $1.uuidString }) {
            try await sql.raw("SELECT id FROM users WHERE id = \(bind: user) FOR NO KEY UPDATE").run()
        }
        return snapshot
    }

    static func requirePrepared(_ org: UUID, snapshot: Set<UUID>, adding: UUID? = nil,
                                on db: any Database, path: String) async throws {
        guard try await owners(org, on: db) == snapshot else {
            throw conflict("organization-owners-changed", detail: "조직 소유자가 변경되었습니다. 다시 시도하세요.", path: path)
        }
        for id in snapshot.union(adding.map { [$0] } ?? []) {
            guard let user = try await User.find(id, on: db), user.passwordHash != nil,
                  let factor = try await UserTOTP.query(on: db).filter(\.$user.$id == id).first(),
                  factor.confirmedAt != nil else {
                throw conflict("sso-emergency-preparation-required", detail: "모든 소유자가 비밀번호와 인증 앱을 등록해야 합니다.", path: path)
            }
        }
    }

    private static func conflict(_ type: String, detail: String, path: String) -> RegistryAbort {
        var problem = RegistryProblem.conflict(detail: detail, instance: path)
        problem.type = "https://swiftregistry.io/problems/" + type
        return RegistryAbort(problem)
    }
}
