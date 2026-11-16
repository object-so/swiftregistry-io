import Vapor
import XCTest
@testable import RegistryAPI

final class AccountCredentialRoutingTests: XCTestCase {
    func testProductionAuthCollectionRegistersEachCredentialRouteExactlyOnce() async throws {
        let app = try await Application.make(.testing)
        do {
            try app.register(collection: AuthController())
            let keys = app.routes.all.map { route in
                let path = route.path.map { component -> String in
                    switch component {
                    case let .constant(value): value
                    case .parameter: ":"
                    default: "*"
                    }
                }.joined(separator: "/")
                return "\(route.method) \(path)"
            }
            for key in [
                "POST api/account/reauth/status", "POST api/account/reauth/password",
                "POST api/account/reauth/passkey/options", "POST api/account/reauth/passkey",
                "POST api/account/reauth/social/:", "POST api/account/reauth/mfa",
                "POST api/account/reauth/sso/:", "GET api/account/reauth/sso/saml/complete",
                "POST api/account/connections/:/start", "DELETE api/account/connections/:",
                "POST api/account/password", "DELETE api/account/password",
                "POST api/account/passkeys/options", "POST api/account/passkeys", "DELETE api/account/passkeys/:",
                "POST api/auth/passkey/options", "POST api/auth/passkey",
            ] { XCTAssertEqual(keys.filter { $0 == key }.count, 1, key) }
            try await app.asyncShutdown()
        } catch { try? await app.asyncShutdown(); throw error }
    }
}
