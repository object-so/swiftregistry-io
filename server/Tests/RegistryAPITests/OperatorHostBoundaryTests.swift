import RegistryCore
@testable import RegistryAPI
import XCTVapor

final class OperatorHostBoundaryTests: XCTestCase {
    func testAdminHostCannotReachCustomerAndCustomerPreflightCannotOpenOperatorAPI() async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.middleware.use(DashboardCORSMiddleware(origins: ["https://console.example.com"]))
            app.tokenHasher = try TokenHasher(pepper: "operator-host-boundary-fixture")
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            try configureOperatorAuthentication(app, environment: { key in
                key == "ADMIN_ORIGIN" ? origin.origin : nil
            })
            try app.register(collection: AuthController())
            app.get("api", "admin", ":version") { _ in HTTPStatus.ok }
            try await app.test(.GET, "api/auth/csrf", headers: ["Host": origin.authority], afterResponse: { response async in
                XCTAssertEqual(response.status, .notFound)
                XCTAssertNil(response.headers.first(name: .setCookie))
            })
            try await app.test(.OPTIONS, "api/operator/auth/passkey/options", headers: [
                "Host": origin.authority, "Origin": "https://console.example.com",
                "Access-Control-Request-Method": "POST", "Access-Control-Request-Headers": "content-type,x-csrf-token",
            ], afterResponse: { response async in
                XCTAssertEqual(response.status, .forbidden)
                XCTAssertNil(response.headers.first(name: "Access-Control-Allow-Origin"))
            })
            try await app.test(.GET, "api/auth/csrf", headers: ["Host": "admin.example.com:444"], afterResponse: { response async in
                XCTAssertEqual(response.status, .notFound)
                XCTAssertNil(response.headers.first(name: .setCookie))
            })
            try await app.test(.GET, "api/auth/csrf", headers: ["Host": "console.example.com"], afterResponse: { response async in
                XCTAssertEqual(response.status, .ok)
                XCTAssertTrue(response.headers.first(name: .setCookie)?.contains("swr_csrf=") == true)
            })
            try await app.test(.GET, "api/operator/auth/csrf", headers: ["Host": origin.authority], afterResponse: { response async in
                XCTAssertEqual(response.status, .ok)
                XCTAssertTrue(response.headers.first(name: .setCookie)?.contains("swr_operator_csrf=") == true)
            })
            try await app.test(.GET, "api/operator/auth/csrf", headers: [
                "Host": "console.example.com", "X-Forwarded-Host": origin.authority,
            ], afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            try await app.test(.GET, "api/admin/1.0.0", headers: ["Host": "registry.example.com"], afterResponse: { response async in
                XCTAssertEqual(response.status, .ok)
            })
            try await app.asyncShutdown()
        } catch { try? await app.asyncShutdown(); throw error }
    }

    func testOperatorBudgetsAreSeparateAndCannotBorrowBearerAuthority() async throws {
        let app = try await Application.make(.testing)
        let auth = RegistryRateLimitTests.Authenticator()
        do {
            app.middleware.use(ProblemErrorMiddleware())
            app.publishAuthenticatorFactory = { _ in auth }
            try configureRegistryRateLimiting(app, settings: .init(anonymous: 1, authenticated: 3, windowSeconds: 60))
            app.post("api", "operator", "auth", "passkey", "options") { _ in HTTPStatus.ok }
            app.get("api", "operator", "auth", "csrf") { _ in HTTPStatus.ok }
            app.post("api", "auth", "login") { _ in HTTPStatus.ok }
            try await app.test(.POST, "api/operator/auth/passkey/options") { response async in XCTAssertEqual(response.status, .ok) }
            try await app.test(.GET, "api/operator/auth/csrf", headers: ["Authorization": "Bearer good"]) { response async in
                XCTAssertEqual(response.status, .tooManyRequests)
                XCTAssertNotNil(response.headers.first(name: "Retry-After"))
            }
            try await app.test(.POST, "api/auth/login") { response async in XCTAssertEqual(response.status, .ok) }
            let calls = await auth.calls
            XCTAssertEqual(calls, 0)
            try await app.asyncShutdown()
        } catch { try? await app.asyncShutdown(); throw error }
    }

    func testExplicitConfigurationCannotShareACustomerRegistryOrPublicHostname() throws {
        XCTAssertNil(try OperatorOrigin.configured(environment: { _ in nil }, production: true))
        for key in ["APP_ORIGIN", "LEGACY_APP_ORIGIN", "REGISTRY_BASE_URL", "PUBLIC_HOST"] {
            XCTAssertThrowsError(try OperatorOrigin.configured(environment: { name in
                if name == "ADMIN_ORIGIN" { return "https://admin.example.com" }
                if name == key { return key == "PUBLIC_HOST" ? "ADMIN.example.com" : "https://ADMIN.example.com:444" }
                return nil
            }, production: true))
        }
        XCTAssertThrowsError(try OperatorOrigin.configured(environment: { _ in "http://admin.example.com" }, production: true))
    }
}
