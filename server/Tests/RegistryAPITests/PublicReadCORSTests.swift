import XCTVapor
@testable import RegistryAPI

final class PublicReadCORSTests: XCTestCase {
    private let appOrigin = "https://app.example.com"
    private let siteOrigin = "https://site.example.com"

    private func withApp(_ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        RegistryRouting.installProblemRenderer(app)
        app.middleware.use(PublicReadCORSMiddleware(origins: [appOrigin, siteOrigin]), at: .beginning)
        app.middleware.use(DashboardCORSMiddleware(origins: [appOrigin]), at: .beginning)
        app.get("api", "probe") { _ in HTTPStatus.ok }
        app.get("api", "status", "incidents") { _ in HTTPStatus.ok }
        app.get("api", "status", "incidents", ":id") { _ throws -> HTTPStatus in throw Abort(.notFound) }
        app.get("demo", "example") { _ in HTTPStatus.ok }
        app.get("demo", "example", ":version") { _ throws -> HTTPStatus in
            throw RegistryAbort(.init(title: "Too Many Requests", status: 429), headers: ["Retry-After": "9", "Cache-Control": "no-store"])
        }
        do { try await body(app) }
        catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }

    func testConfigurationAndNamespaceBoundaries() throws {
        XCTAssertEqual(try PublicReadCORSMiddleware.origins(nil, production: true), ["https://app.swiftregistry.io", "https://swiftregistry.io"])
        XCTAssertEqual(try PublicReadCORSMiddleware.origins("https://SITE.example.com:443/", production: true), ["https://site.example.com"])
        for value in ["*", "null", "http://site.example.com", "https://user:password@site.example.com", "https://site.example.com/path", "https://site.example.com?x=1", "https://site.example.com,"] {
            XCTAssertThrowsError(try PublicReadCORSMiddleware.origins(value, production: true))
        }
        for path in ["/api/auth/me", "/api/orgs/id", "/api/tokens", "/login", "/healthz", "/readyz", "/API/probe", "/demo/example.json/1.0.0"] {
            XCTAssertFalse(PublicReadCORSMiddleware.isPublicPath(path), path)
        }
        for path in ["/demo/example", "/demo/example.json", "/demo/status/1.0.0", "/demo/example/1.0.0/Package.swift", "/identifiers", "/api/status/incidents", "/api/status/incidents/fixture"] {
            XCTAssertTrue(PublicReadCORSMiddleware.isPublicPath(path), path)
        }
    }

    func testPublicAndDashboardPoliciesAreDisjoint() async throws {
        try await withApp { app in
            try await app.test(.GET, "api/status/incidents", headers: ["Origin": self.appOrigin]) { res async in
                XCTAssertEqual(res.headers.first(name: .accessControlAllowOrigin), self.appOrigin)
                XCTAssertNil(res.headers.first(name: .accessControlAllowCredentials))
            }
            try await app.test(.GET, "api/probe", headers: ["Origin": self.appOrigin]) { res async in
                XCTAssertEqual(res.headers.first(name: .accessControlAllowCredentials), "true")
            }
        }
    }

    func testPublicReadsExposeVersionAndRetryHeadersOnSuccessAndErrors() async throws {
        try await withApp { app in
            for path in ["api/status/incidents", "api/status/incidents/unknown", "demo/example", "demo/example/1.0.0"] {
                try await app.test(.GET, path, headers: ["Origin": self.siteOrigin]) { res async in
                    XCTAssertEqual(res.headers.first(name: .accessControlAllowOrigin), self.siteOrigin)
                    XCTAssertNil(res.headers.first(name: .accessControlAllowCredentials))
                    let exposed = res.headers[.accessControlExpose].joined().lowercased()
                    XCTAssertTrue(exposed.contains("content-version"))
                    XCTAssertTrue(exposed.contains("retry-after"))
                    XCTAssertTrue(res.headers[.vary].joined().lowercased().contains("origin"))
                    if path == "demo/example/1.0.0" {
                        XCTAssertEqual(res.status, .tooManyRequests)
                        XCTAssertEqual(res.headers.first(name: .retryAfter), "9")
                        XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                    }
                }
            }
        }
    }

    func testPreflightDoesNotGrantCredentialsAuthorizationOrWrites() async throws {
        try await withApp { app in
            for path in ["api/status/incidents", "demo/example", "demo/example.json"] {
                try await app.test(.OPTIONS, path, headers: ["Origin": self.siteOrigin, "Access-Control-Request-Method": "GET", "Access-Control-Request-Headers": "Accept-Language"]) { res async in
                    XCTAssertEqual(res.headers.first(name: .accessControlAllowOrigin), self.siteOrigin)
                    XCTAssertNil(res.headers.first(name: .accessControlAllowCredentials))
                    let methods = res.headers[.accessControlAllowMethods].joined()
                    XCTAssertTrue(methods.contains("GET"))
                    XCTAssertFalse(methods.contains("POST"))
                    XCTAssertFalse(methods.contains("PUT"))
                    let headers = res.headers[.accessControlAllowHeaders].joined().lowercased()
                    XCTAssertTrue(headers.contains("accept-language"))
                    XCTAssertFalse(headers.contains("authorization"))
                    XCTAssertFalse(headers.contains("x-csrf-token"))
                }
            }
        }
    }

    func testUnlistedOriginsAndProtectedPathsDoNotGainPublicCORS() async throws {
        try await withApp { app in
            for (path, origin) in [("api/status/incidents", "https://evil.example.com"), ("api/status/incidents", "null"), ("api/probe", self.siteOrigin), ("healthz", self.siteOrigin), ("login", self.siteOrigin)] {
                try await app.test(.GET, path, headers: ["Origin": origin]) { res async in
                    XCTAssertNil(res.headers.first(name: .accessControlAllowOrigin))
                }
            }
        }
    }
}
