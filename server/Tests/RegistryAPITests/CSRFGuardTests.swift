import XCTVapor
import RegistryCore
@testable import RegistryAPI

final class CSRFGuardTests: XCTestCase {
    func testSessionWriteWithoutCSRFIsRejectedBeforeHandler() async throws {
        let app = try await Application.make(.testing)
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = try TokenHasher(pepper: "fixture-pepper")
        let session = OrgRouteTests.StubSession(actor: OrgRouteTests.actor())
        app.sessionStoreFactory = { _ in session }
        let calls = Calls()
        app.grouped(SessionGuard()).post("state") { _ async -> HTTPStatus in
            await calls.hit()
            return .ok
        }
        do {
            try await app.test(.POST, "state", headers: ["Cookie": "swr_session=fixture-session"], afterResponse: { response async in
                XCTAssertEqual(response.status, .forbidden)
            })
            let count = await calls.count
            XCTAssertEqual(count, 0)
            let nonce = "fixture-nonce-012345678901234567890123456789"
            let token = app.tokenHasher!.csrfToken(sessionToken: "fixture-session", nonce: nonce)
            try await app.test(.POST, "state", headers: [
                "Cookie": "swr_session=fixture-session; swr_csrf=\(token)", "X-CSRF-Token": token,
            ], afterResponse: { response async in XCTAssertEqual(response.status, .ok) })
            let wrongSession = app.tokenHasher!.csrfToken(sessionToken: "other-session", nonce: nonce)
            for (cookie, header) in [(token, token + "0"), (wrongSession, wrongSession), (token, "")] {
                try await app.test(.POST, "state", headers: [
                    "Cookie": "swr_session=fixture-session; swr_csrf=\(cookie)", "X-CSRF-Token": header,
                ], afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            }
            let finalCount = await calls.count
            XCTAssertEqual(finalCount, 1)
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testCSRFEndpointIssuesSecureBoundCookie() async throws {
        let app = try await Application.make(.production)
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = try TokenHasher(pepper: "fixture-pepper")
        try app.register(collection: AuthController())
        do {
            try await app.test(.GET, "api/auth/csrf", headers: ["Cookie": "swr_session=fixture-session"], afterResponse: { response async throws in
                XCTAssertEqual(response.status, .ok)
                let token = try response.content.decode(CSRFTokenResponse.self).token
                XCTAssertTrue(app.tokenHasher!.verifiesCSRFToken(token, sessionToken: "fixture-session"))
                let cookie = response.headers.first(name: .setCookie) ?? ""
                XCTAssertTrue(cookie.contains("__Host-swr_csrf="))
                XCTAssertTrue(cookie.lowercased().contains("secure"))
                XCTAssertTrue(cookie.lowercased().contains("samesite=lax"))
                XCTAssertTrue(cookie.contains("Path=/"))
                XCTAssertFalse(cookie.lowercased().contains("domain="))
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
            })
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    actor Calls {
        var count = 0
        func hit() { count += 1 }
    }
}
