import XCTVapor
@testable import RegistryAPI
import RegistryCore
import RegistryTestSupport

/// SE-0292 §4.5 식별자 역조회 라우트를 DB 없이 검증한다(InMemoryPackageQuery + ReadFixtures).
final class IdentifiersRouteTests: XCTestCase {
    private static let registryAccept = "application/vnd.swift.registry.v1+json"

    private func withIdentifiers(_ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.packageQueryFactory = { _ in ReadFixtures.query }
            app.registryBaseURL = "https://registry.test"
            let registry = RegistryRouting.group(app)
            try registry.register(collection: IdentifiersController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func decodeJSON(_ buffer: ByteBuffer) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(buffer: buffer)) as? [String: Any])
    }

    func testLookupReturnsIdentifiers() async throws {
        try await withIdentifiers { app in
            try await app.test(.GET, "identifiers?url=https://github.com/demo/example", headers: ["Accept": Self.registryAccept]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                let json = try self.decodeJSON(res.body)
                XCTAssertEqual(json["identifiers"] as? [String], ["demo.example"])
            }
        }
    }

    func testLookupCanonicalizesEquivalentURLs() async throws {
        // .git 접미사·대문자 호스트도 동일 canonical로 매칭(2차 정규화기 없음).
        try await withIdentifiers { app in
            for url in ["https://github.com/demo/example.git", "HTTPS://GitHub.com/demo/example"] {
                let encoded = url.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? url
                try await app.test(.GET, "identifiers?url=\(encoded)", headers: ["Accept": Self.registryAccept]) { res async throws in
                    XCTAssertEqual(res.status, .ok, "url=\(url)")
                    let json = try self.decodeJSON(res.body)
                    XCTAssertEqual(json["identifiers"] as? [String], ["demo.example"])
                }
            }
        }
    }

    func testMissingURLParameterReturns400() async throws {
        try await withIdentifiers { app in
            try await app.test(.GET, "identifiers", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .badRequest)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
            // 빈 값도 400.
            try await app.test(.GET, "identifiers?url=", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .badRequest)
            }
        }
    }

    func testUnmappedURLReturns404() async throws {
        try await withIdentifiers { app in
            let encoded = "https://github.com/demo/unmapped".addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed)!
            try await app.test(.GET, "identifiers?url=\(encoded)", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testInvalidURLReturns400() async throws {
        try await withIdentifiers { app in
            // 파싱 불가한 URL(스킴 없음 등) → invalidURL → 400.
            try await app.test(.GET, "identifiers?url=not-a-url", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .badRequest)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }
}

private extension CharacterSet {
    /// query 값 인코딩용(예약문자 인코딩, `/`·`:` 포함).
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()
}
