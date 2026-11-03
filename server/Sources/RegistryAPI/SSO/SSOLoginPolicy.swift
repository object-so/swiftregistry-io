import Fluent
import Foundation
import RegistryCore
import Vapor

/// A user belonging to several organizations must satisfy every enforced membership.
enum SSOLoginPolicy {
    static func emergencyOwner(_ user: UUID, on db: any Database) async throws -> Bool {
        let memberships = try await Membership.query(on: db).filter(\.$user.$id == user).all()
        var emergency = false
        for membership in memberships {
            if try await OrganizationSSO.query(on: db).filter(\.$organization.$id == membership.$organization.id)
                .filter(\.$enabled == true).filter(\.$enforced == true).first() != nil {
                // Keep enforcement on downgrade; otherwise expiration would silently open password access.
                guard membership.role == .owner else { throw denied() }
                emergency = true
            }
        }
        return emergency
    }
    static func denied() -> RegistryAbort { RegistryAbort(.forbidden(detail: "조직 정책에 따라 SSO로 로그인하세요.", instance: "/api/auth/login")) }
}
