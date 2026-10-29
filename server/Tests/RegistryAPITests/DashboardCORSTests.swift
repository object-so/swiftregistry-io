import XCTVapor
@testable import RegistryAPI

final class DashboardCORSTests: XCTestCase {
    func testAllowListAndHostSurfaceAreSeparate() async throws {
        let app = try await Application.make(.testing)
        RegistryRouting.installProblemRenderer(app)
        app.middleware.use(DashboardCORSMiddleware(origins: ["https://app.example.com"]), at: .beginning)
        app.get("api", "probe") { _ -> HTTPStatus in .ok }
        app.get("demo", "example") { _ -> HTTPStatus in .ok }
        app.get("api", "failure") { _ throws -> HTTPStatus in throw Abort(.badRequest) }
        do {
            for path in ["api/probe", "api/failure"] {
                try await app.test(.GET, path, headers: ["Origin": "https://app.example.com"], afterResponse: { response async in
                    XCTAssertEqual(response.headers.first(name: .accessControlAllowOrigin), "https://app.example.com")
                    XCTAssertEqual(response.headers.first(name: .accessControlAllowCredentials), "true")
                    XCTAssertTrue(response.headers[.vary].joined().lowercased().contains("origin"))
                })
            }
            for (path, origin) in [("api/probe", "https://evil.example.com"), ("demo/example", "https://app.example.com")] {
                try await app.test(.GET, path, headers: ["Origin": origin], afterResponse: { response async in
                    XCTAssertNil(response.headers.first(name: .accessControlAllowOrigin))
                })
            }
            try await app.test(.OPTIONS, "api/probe", headers: ["Origin": "https://app.example.com", "Access-Control-Request-Method": "POST"], afterResponse: { response async in
                XCTAssertEqual(response.headers.first(name: .accessControlAllowOrigin), "https://app.example.com")
                XCTAssertTrue((response.headers.first(name: .accessControlAllowHeaders) ?? "").lowercased().contains("x-csrf-token"))
                XCTAssertFalse((response.headers.first(name: .accessControlAllowMethods) ?? "").contains("*"))
            })
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testConfigurationRejectsUnsafeOrigins() throws {
        XCTAssertEqual(try DashboardCORSMiddleware.origins("https://APP.example.com:443/", production: true), ["https://app.example.com"])
        for value in ["*", "null", "http://app.example.com", "https://user:password@app.example.com", "https://app.example.com/path", "https://app.example.com?x=1", "https://app.example.com,"] {
            XCTAssertThrowsError(try DashboardCORSMiddleware.origins(value, production: true))
        }
    }
}
