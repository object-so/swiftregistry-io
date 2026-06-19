import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// 협상 + problem+json 미들웨어를 DB 없이 검증한다(테스트용 라우트를 레지스트리 그룹에 마운트).
final class RegistryMiddlewareTests: XCTestCase {
    private func withRegistryApp(_ body: (Application, any RoutesBuilder) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            // 운영과 동일: problem 렌더러는 앱 전역, 협상은 레지스트리 그룹.
            RegistryRouting.installProblemRenderer(app)
            let registry = RegistryRouting.group(app)
            try await body(app, registry)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    func testContentVersionStampedOnSuccess() async throws {
        try await withRegistryApp { app, registry in
            registry.get("ping") { _ in "pong" }
            try await app.test(.GET, "ping", headers: ["Accept": "application/vnd.swift.registry.v1+json"]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
            // Accept 부재 → 기본 v1로 서빙.
            try await app.test(.GET, "ping") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
        }
    }

    func testVaryAcceptStampedOnSuccessAndError() async throws {
        // 협상 응답은 Accept에 종속 → 공유 캐시 오염 방지용 Vary: Accept 보장(성공·오류 모두).
        try await withRegistryApp { app, registry in
            registry.get("ping") { _ in "pong" }
            try await app.test(.GET, "ping") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.headers[.vary].contains { $0.range(of: "Accept", options: .caseInsensitive) != nil })
            }
            try await app.test(.GET, "ping", headers: ["Accept": "application/vnd.swift.registry.v2+json"]) { res async in
                XCTAssertEqual(res.status, .unsupportedMediaType)
                XCTAssertTrue(res.headers[.vary].contains { $0.range(of: "Accept", options: .caseInsensitive) != nil })
            }
        }
    }

    func testIncompatibleAcceptReturns406() async throws {
        // 명시적이지만 호환 불가한 Accept(text/html)는 기본 서빙이 아니라 406.
        try await withRegistryApp { app, registry in
            registry.get("ping") { _ in "pong" }
            try await app.test(.GET, "ping", headers: ["Accept": "text/html"]) { res async in
                XCTAssertEqual(res.status, .notAcceptable)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testUnsupportedVersionReturns415ProblemJSON() async throws {
        try await withRegistryApp { app, registry in
            registry.get("ping") { _ in "pong" }
            try await app.test(.GET, "ping", headers: ["Accept": "application/vnd.swift.registry.v2+json"]) { res async in
                XCTAssertEqual(res.status, .unsupportedMediaType)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                XCTAssertContains(res.body.string, "\"status\":415")
            }
        }
    }

    func testThrownReadErrorRendersProblemJSON() async throws {
        try await withRegistryApp { app, registry in
            registry.get("missing") { req -> String in
                throw RegistryAbort(RegistryReadError.packageNotFound, instance: req.url.path)
            }
            try await app.test(.GET, "missing") { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                let body = res.body.string
                XCTAssertContains(body, "\"status\":404")
                XCTAssertContains(body, "\"title\":\"Not Found\"")
                XCTAssertContains(body, "\"instance\":\"/missing\"")
            }
        }
    }

    func testMalformedVersionReturns400() async throws {
        try await withRegistryApp { app, registry in
            registry.get("ping") { _ in "pong" }
            try await app.test(.GET, "ping", headers: ["Accept": "application/vnd.swift.registry.vx+json"]) { res async in
                XCTAssertEqual(res.status, .badRequest)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
        }
    }

    func testQualityZeroReturns406() async throws {
        try await withRegistryApp { app, registry in
            registry.get("ping") { _ in "pong" }
            try await app.test(.GET, "ping", headers: ["Accept": "application/vnd.swift.registry.v1+json;q=0"]) { res async in
                XCTAssertEqual(res.status, .notAcceptable)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testPreservesAbortHeaders() async throws {
        // AbortError가 운반한 헤더(예: 405의 Allow)는 problem 응답에서도 보존된다.
        try await withRegistryApp { app, registry in
            registry.get("guarded") { _ -> String in
                throw Abort(.methodNotAllowed, headers: ["Allow": "GET, HEAD"])
            }
            try await app.test(.GET, "guarded") { res async in
                XCTAssertEqual(res.status, .methodNotAllowed)
                XCTAssertEqual(res.headers.first(name: "Allow"), "GET, HEAD")
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
        }
    }

    func testRouterMissRendersProblemJSON() async throws {
        // 매칭되지 않는 경로(라우터 미스)도 전역 problem 렌더러로 problem+json + Content-Version.
        try await withRegistryApp { app, registry in
            registry.get("ping") { _ in "pong" }
            try await app.test(.GET, "no-such-route") { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                XCTAssertContains(res.body.string, "\"status\":404")
            }
        }
    }

    func testUnknownErrorMapsTo500WithoutLeak() async throws {
        struct SecretError: Error { let secret = "do-not-leak" }
        try await withRegistryApp { app, registry in
            registry.get("boom") { _ -> String in throw SecretError() }
            try await app.test(.GET, "boom") { res async in
                XCTAssertEqual(res.status, .internalServerError)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                let body = res.body.string
                XCTAssertContains(body, "\"status\":500")
                XCTAssertFalse(body.contains("do-not-leak"), "내부 오류 상세가 노출되면 안 됩니다")
            }
        }
    }
}
