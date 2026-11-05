import XCTVapor
@testable import RegistryAPI
import RegistryCore
import RegistryTestSupport

final class AvailabilityRouteTests: XCTestCase {
    private struct StubReadAuthenticator: PublishAuthenticator {
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            guard bearer == "availability-reader" else { throw AuthError.invalidToken }
            return PublishIdentity(userID: UUID(), organizationID: UUID(),
                                   actorLabel: "availability-reader", scopes: [.packageRead])
        }
    }

    private func withReadApp(_ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.packageQueryFactory = { _ in ReadFixtures.query }
            app.registryBaseURL = "https://registry.test"
            app.publishAuthenticatorFactory = { _ in StubReadAuthenticator() }
            // 운영 라우트 등록을 사용해 availability의 읽기 그룹 누락도 검출한다.
            try routes(app)
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func assertAvailable(headers: HTTPHeaders = [:]) async throws {
        try await withReadApp { app in
            try await app.test(.GET, "availability", headers: headers) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                XCTAssertEqual(res.body.string, #"{"capabilities":{"search":{}}}"#)
            }
        }
    }

    func testAvailabilityWithoutAccept() async throws {
        try await assertAvailable()
    }

    func testAvailabilityWithRegistryV1Accept() async throws {
        try await assertAvailable(headers: ["Accept": "application/vnd.swift.registry.v1+json"])
    }

    func testAvailabilityWithJSONAccept() async throws {
        try await assertAvailable(headers: ["Accept": "application/json"])
    }

    func testAvailabilityRejectsUnsupportedVersion() async throws {
        try await withReadApp { app in
            try await app.test(.GET, "availability", headers: ["Accept": "application/vnd.swift.registry.v2+json"]) { res async in
                XCTAssertEqual(res.status, .unsupportedMediaType)
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
        }
    }

    func testAvailabilityWithPrivateReadToken() async throws {
        try await assertAvailable(headers: ["Authorization": "Bearer availability-reader"])
    }

    func testAvailabilityCachePolicyMatchesPackageRead() async throws {
        try await withReadApp { app in
            for credentialed in [false, true] {
                var headers: HTTPHeaders = [:]
                if credentialed { headers.add(name: .authorization, value: "Bearer availability-reader") }
                var packageCache: String?
                var packageVary: Set<String> = []
                try await app.test(.GET, "demo/example", headers: headers) { res async in
                    XCTAssertEqual(res.status, .ok)
                    packageCache = res.headers.first(name: .cacheControl)
                    packageVary = self.varyTokens(res.headers)
                }
                try await app.test(.GET, "availability", headers: headers) { res async in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), packageCache)
                    XCTAssertEqual(res.headers.first(name: .cacheControl),
                                   credentialed ? "private, no-store" : "public, max-age=60")
                    XCTAssertEqual(self.varyTokens(res.headers), packageVary)
                    XCTAssertEqual(self.varyTokens(res.headers), ["accept", "authorization"])
                }
            }
        }
    }

    func testAvailabilityUsesApplicationCapabilities() async throws {
        try await withReadApp { app in
            app.registryCapabilities = RegistryCapabilities(capabilities: ["search": [:]])
            try await app.test(.GET, "availability") { res async throws in
                XCTAssertEqual(res.status, .ok)
                let body = try res.content.decode(RegistryCapabilities.self)
                XCTAssertEqual(body.capabilities, ["search": [:]])
            }
        }
    }

    private func varyTokens(_ headers: HTTPHeaders) -> Set<String> {
        Set(headers[.vary].flatMap { $0.split(separator: ",") }
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
    }
}
