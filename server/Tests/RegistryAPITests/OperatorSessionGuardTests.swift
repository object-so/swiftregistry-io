import RegistryCore
@testable import RegistryAPI
import XCTVapor

final class OperatorSessionGuardTests: XCTestCase {
    func testOperatorCookieCannotAuthenticateCustomerRoutes() async throws {
        let app = try await Application.make(.testing)
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = try TokenHasher(pepper: "operator-to-customer-fixture")
        let customer = OrgRouteTests.StubSession(actor: OrgRouteTests.actor())
        app.sessionStoreFactory = { _ in customer }
        let calls = CSRFGuardTests.Calls()
        app.grouped(SessionGuard()).get("customer-test") { _ async -> HTTPStatus in
            await calls.hit(); return .ok
        }
        do {
            try await app.test(.GET, "customer-test", headers: [
                "Cookie": "swr_operator_session=operator-only-token",
            ], afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            let count = await calls.count
            XCTAssertEqual(count, 0)
        } catch {
            try await app.asyncShutdown(); throw error
        }
        try await app.asyncShutdown()
    }

    func testAuthCollectionIssuesOnlyOperatorCSRFAndRejectsCustomerMeAndOptions() async throws {
        let app = try await Application.make(.testing)
        RegistryRouting.installProblemRenderer(app)
        let tokens = try TokenHasher(pepper: "operator-controller-synthetic-fixture")
        app.tokenHasher = tokens
        let origin = try OperatorOrigin("https://admin.example.com", production: false)
        try app.register(collection: OperatorAuthController(origin: origin))
        do {
            try await app.test(.GET, "api/operator/auth/csrf", headers: ["Host": origin.authority], afterResponse: { response async throws in
                XCTAssertEqual(response.status, .ok)
                let result = try response.content.decode(OperatorAuthController.CSRF.self)
                XCTAssertTrue(OperatorCSRF.verifies(result.token, hasher: tokens, session: ""))
                let cookie = response.headers.first(name: .setCookie) ?? ""
                XCTAssertTrue(cookie.contains("swr_operator_csrf="))
                XCTAssertFalse(cookie.lowercased().contains("domain="))
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
            })
            try await app.test(.GET, "api/operator/auth/me", headers: [
                "Host": origin.authority, "Cookie": "swr_session=customer-session",
            ], afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            try await app.test(.POST, "api/operator/auth/passkey/options", headers: [
                "Host": origin.authority, "Origin": origin.origin, "Content-Type": "application/json",
            ], afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
        } catch {
            try await app.asyncShutdown(); throw error
        }
        try await app.asyncShutdown()
    }

    func testCustomerCookieAndForwardedHostCannotEnterOperatorHandler() async throws {
        let app = try await Application.make(.testing)
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = try TokenHasher(pepper: "operator-guard-synthetic-fixture")
        let origin = try OperatorOrigin("https://admin.example.com", production: false)
        let calls = CSRFGuardTests.Calls()
        let routes = app.grouped(AccountSecurityBoundary(), OperatorSessionGuard(origin: origin))
        routes.get("operator-test") { request async -> HTTPStatus in
            await calls.hit()
            XCTAssertNil(request.authenticatedActor)
            return .ok
        }
        routes.post("operator-test") { _ async -> HTTPStatus in
            await calls.hit()
            return .ok
        }
        do {
            try await app.test(.GET, "operator-test", headers: [
                "Host": "admin.example.com", "Cookie": "swr_session=customer-session",
            ], afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            try await app.test(.GET, "operator-test", headers: [
                "Host": "console.example.com", "X-Forwarded-Host": "admin.example.com",
            ], afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            try await app.test(.POST, "operator-test", headers: [
                "Host": "admin.example.com", "Origin": "https://console.example.com",
            ], afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            let customerCSRF = DashboardCSRF.token(hasher: try XCTUnwrap(app.tokenHasher), session: "customer-session")
            try await app.test(.POST, "operator-test", headers: [
                "Host": "admin.example.com", "Origin": origin.origin,
                "Cookie": "swr_session=customer-session; swr_csrf=\(customerCSRF)", "X-CSRF-Token": customerCSRF,
            ], afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            let count = await calls.count
            XCTAssertEqual(count, 0)
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
