import Foundation
import XCTVapor
@testable import RegistryAPI

final class DashboardCachePolicyTests: XCTestCase {
    private func withApp(_ exercise: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        app.middleware.use(EarlyDashboardReply(), at: .beginning)
        app.middleware.use(DashboardCORSMiddleware(origins: ["https://console.fixture.invalid"]), at: .beginning)
        RegistryRouting.installProblemRenderer(app)
        app.get("api", "probe") { _ -> Response in
            Response(status: .ok, headers: ["Cache-Control": "public, max-age=600", "Vary": "Origin"], body: .init(string: "fixture"))
        }
        app.get("api", "failure") { _ throws -> HTTPStatus in throw Abort(.notFound) }
        app.get("api", "limited") { _ -> HTTPStatus in .ok }
        app.grouped(ReadCachePolicyMiddleware()).get("fixture", "kit") { _ -> Response in
            Response(status: .ok, headers: ["Cache-Control": "public, max-age=60"])
        }
        app.get("api", "status", "incidents") { _ -> Response in
            Response(status: .ok, headers: ["Cache-Control": "no-store"])
        }
        do { try await exercise(app) }
        catch { try await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }

    private static func assertPrivate(_ headers: HTTPHeaders, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(headers.first(name: .cacheControl), "private, no-store", file: file, line: line)
        let vary = Set(headers[.vary].flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } })
        XCTAssertTrue(vary.contains("cookie"), file: file, line: line)
        XCTAssertTrue(vary.contains("authorization"), file: file, line: line)
    }

    func testManagementSuccessIsPrivateForAnonymousCookieAndBearerRequests() async throws {
        try await withApp { app in
            let credentials: [HTTPHeaders] = [[:], ["Cookie": "swr_session=fixture"], ["Authorization": "Bearer fixture-token"]]
            for headers in credentials {
                try await app.test(.GET, "/api/probe", headers: headers, afterResponse: { response async in
                    XCTAssertEqual(response.status, .ok)
                    Self.assertPrivate(response.headers)
                    XCTAssertTrue(response.headers[.vary].joined().lowercased().contains("origin"))
                })
            }
        }
    }

    func testManagementErrorsAndRouterMissesArePrivate() async throws {
        try await withApp { app in
            for path in ["/api/failure", "/api/missing", "/api/status/incidents-private"] {
                try await app.test(.GET, path, headers: ["Cookie": "swr_session=fixture"], afterResponse: { response async in
                    XCTAssertEqual(response.status, .notFound)
                    Self.assertPrivate(response.headers)
                })
            }
        }
    }

    func testEarlyMiddlewareResponsesArePrivate() async throws {
        try await withApp { app in
            try await app.test(.GET, "/api/limited", afterResponse: { response async in
                XCTAssertEqual(response.status, .tooManyRequests)
                Self.assertPrivate(response.headers)
            })
        }
    }

    func testCorsPreflightIsPrivateAndPreservesTheAllowedOrigin() async throws {
        try await withApp { app in
            try await app.test(.OPTIONS, "/api/probe", headers: ["Origin": "https://console.fixture.invalid", "Access-Control-Request-Method": "GET"], afterResponse: { response async in
                XCTAssertLessThan(response.status.code, 300)
                XCTAssertEqual(response.headers.first(name: .accessControlAllowOrigin), "https://console.fixture.invalid")
                Self.assertPrivate(response.headers)
            })
        }
    }

    func testRegistryAuthorizationCachePolicyIsUnchanged() async throws {
        try await withApp { app in
            try await app.test(.GET, "/fixture/kit", afterResponse: { response async in
                XCTAssertEqual(response.headers.first(name: .cacheControl), "public, max-age=60")
                XCTAssertFalse(response.headers[.vary].joined().lowercased().contains("cookie"))
            })
            try await app.test(.GET, "/fixture/kit", headers: ["Authorization": "Bearer fixture-token"], afterResponse: { response async in
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                XCTAssertFalse(response.headers[.vary].joined().lowercased().contains("cookie"))
            })
        }
    }

    func testPublicIncidentPolicyIsNotReclassifiedAsPrivate() async throws {
        try await withApp { app in
            try await app.test(.GET, "/api/status/incidents", afterResponse: { response async in
                XCTAssertEqual(response.headers.first(name: .cacheControl), "no-store")
                XCTAssertFalse(response.headers[.vary].joined().lowercased().contains("cookie"))
            })
        }
    }
}

private struct EarlyDashboardReply: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        if request.url.path == "/api/limited" { return Response(status: .tooManyRequests) }
        return try await next.respond(to: request)
    }
}
