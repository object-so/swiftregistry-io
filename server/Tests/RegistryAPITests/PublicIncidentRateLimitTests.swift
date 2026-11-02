import Foundation
import XCTVapor
import RegistryCore
@testable import RegistryAPI

final class PublicIncidentRateLimitTests: XCTestCase {
    private actor Authenticator: PublishAuthenticator {
        var calls = 0
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            calls += 1
            return PublishIdentity(tokenID: UUID(), scopes: [.read])
        }
    }

    private func withApp(counterFails: Bool = false, _ body: (Application, Authenticator) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        let auth = Authenticator()
        do {
            RegistryRouting.installProblemRenderer(app)
            app.publishAuthenticatorFactory = { _ in auth }
            let settings = RegistryRateLimitSettings(anonymous: 1, authenticated: 3, windowSeconds: 60)
            if counterFails {
                app.middleware.use(RegistryRateLimitMiddleware(settings: settings) { _, _, _, _ in
                    throw NSError(domain: "synthetic-private-counter-error", code: 1)
                })
            } else { try configureRegistryRateLimiting(app, settings: settings) }
            app.get(":scope", "probe") { _ in HTTPStatus.ok }
            app.get("healthz") { _ in HTTPStatus.ok }
            try app.register(collection: PublicIncidentController(snapshot: .init(data: Data(#"{"incidents":[]}"#.utf8))))
            try await app.asyncBoot()
            try await body(app, auth)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func get(_ app: Application, _ path: String = "/api/status/incidents",
                     ip: String = "203.0.113.10", headers: HTTPHeaders = [:]) async throws -> Response {
        let req = Request(application: app, method: .GET, url: .init(path: path), headers: headers,
                          remoteAddress: try .init(ipAddress: ip, port: 4242), on: app.eventLoopGroup.next())
        return try await app.responder.respond(to: req).get()
    }

    func testPublicLimitCannotBorrowBearerBudget() async throws {
        try await withApp { app, auth in
            let first = try await self.get(app)
            XCTAssertEqual(first.status, .ok)
            let denied = try await self.get(app, "/api/status/incidents/unknown", headers: ["Authorization": "Bearer fixture"])
            XCTAssertEqual(denied.status, .tooManyRequests)
            XCTAssertEqual(denied.headers.first(name: .cacheControl), "no-store")
            XCTAssertEqual(denied.headers.first(name: "Content-Version"), "1")
            XCTAssertEqual(denied.headers.first(name: .contentType), "application/problem+json")
            XCTAssertGreaterThan(Int(denied.headers.first(name: .retryAfter) ?? "") ?? 0, 0)
            let calls = await auth.calls
            XCTAssertEqual(calls, 0)
        }
    }

    func testDistinctSocketIPsHaveIndependentBudgetsAndHeadersCannotSpoofThem() async throws {
        try await withApp { app, _ in
            let a = try await self.get(app)
            XCTAssertEqual(a.status, .ok)
            let denied = try await self.get(app, headers: ["X-Forwarded-For": "198.51.100.99"])
            XCTAssertEqual(denied.status, .tooManyRequests)
            let b = try await self.get(app, ip: "2001:db8::10")
            XCTAssertEqual(b.status, .ok)
        }
    }

    func testPublicAndRegistryBudgetsAreSeparateInBothDirections() async throws {
        for publicFirst in [true, false] {
            try await withApp { app, _ in
                let firstPath = publicFirst ? "/api/status/incidents" : "/demo/probe"
                let otherPath = publicFirst ? "/demo/probe" : "/api/status/incidents"
                let first = try await self.get(app, firstPath)
                XCTAssertEqual(first.status, .ok)
                let denied = try await self.get(app, firstPath)
                XCTAssertEqual(denied.status, .tooManyRequests)
                let other = try await self.get(app, otherPath)
                XCTAssertEqual(other.status, .ok)
            }
        }
    }

    func testCounterFailureIsFixed503AndDoesNotAffectHealth() async throws {
        try await withApp(counterFails: true) { app, _ in
            let failed = try await self.get(app)
            XCTAssertEqual(failed.status, .serviceUnavailable)
            XCTAssertEqual(failed.headers.first(name: .cacheControl), "no-store")
            XCTAssertEqual(failed.headers.first(name: "Content-Version"), "1")
            XCTAssertEqual(failed.headers.first(name: .contentType), "application/problem+json")
            let health = try await self.get(app, "/healthz")
            XCTAssertEqual(health.status, .ok)
        }
    }
}
