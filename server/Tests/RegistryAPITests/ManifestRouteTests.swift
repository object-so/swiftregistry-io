import XCTVapor
@testable import RegistryAPI
import RegistryCore
import RegistryTestSupport

/// SE-0292 §4.3 매니페스트 라우트를 DB 없이 검증한다(InMemoryPackageQuery + ReadFixtures + 고정 base URL).
final class ManifestRouteTests: XCTestCase {
    private static let baseURL = "https://registry.test"
    private static let swiftAccept = "application/vnd.swift.registry.v1+swift"

    private func withManifestController(
        query: any PackageQuery = ReadFixtures.query,
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.packageQueryFactory = { _ in query }
            app.registryBaseURL = ManifestRouteTests.baseURL
            let registry = RegistryRouting.group(app)
            try registry.register(collection: ManifestController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    // MARK: - 기본 매니페스트(무버전)

    func testDefaultManifest() async throws {
        try await withManifestController { app in
            try await app.test(.GET, "demo/example/1.0.0/Package.swift", headers: ["Accept": Self.swiftAccept]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentType), "text/x-swift")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                XCTAssertEqual(res.headers.first(name: .contentDisposition), "attachment; filename=\"Package.swift\"")
                XCTAssertTrue(res.body.string.contains("swift-tools-version:5.7"))
                // 가용 alternate를 Link rel="alternate"로 노출(파일명·swift-tools-version 속성 포함).
                let link = res.headers.first(name: .link) ?? ""
                XCTAssertTrue(link.contains("rel=\"alternate\""))
                XCTAssertTrue(link.contains("filename=\"Package@swift-5.9.swift\""))
                XCTAssertTrue(link.contains("swift-tools-version=\"5.9\""))
                XCTAssertTrue(link.contains("?swift-version=5.9"))
                // 매니페스트도 yank로 410이 될 수 있어 immutable 금지(짧은 TTL).
                let cacheControl = res.headers.first(name: .cacheControl) ?? ""
                XCTAssertFalse(cacheControl.contains("immutable"))
                XCTAssertEqual(cacheControl, "public, no-cache, must-revalidate")
            }
        }
    }

    func testEmptySwiftVersionParamRedirects() async throws {
        // `?swift-version=`(빈 값)·bare `?swift-version`은 파라미터 존재 → 협상 요청 → no-match 303.
        try await withManifestController { app in
            for path in ["demo/example/1.0.0/Package.swift?swift-version=", "demo/example/1.0.0/Package.swift?swift-version"] {
                try await app.test(.GET, path, headers: ["Accept": Self.swiftAccept]) { res async in
                    XCTAssertEqual(res.status, .seeOther, "path=\(path)")
                    XCTAssertEqual(res.headers.first(name: .location), "https://registry.test/demo/example/1.0.0/Package.swift")
                }
            }
        }
    }

    // MARK: - swift-version 정확 매칭

    func testExactSwiftVersionMatch() async throws {
        try await withManifestController { app in
            try await app.test(.GET, "demo/example/1.0.0/Package.swift?swift-version=5.9", headers: ["Accept": Self.swiftAccept]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentDisposition), "attachment; filename=\"Package@swift-5.9.swift\"")
                XCTAssertTrue(res.body.string.contains("swift-tools-version:5.9"))
            }
        }
    }

    func testFilenameTokenMatchUsesFilenameNotDeclaredVersion() async throws {
        // 파일명 토큰 "4"(tools 4.0)는 ?swift-version=4로 정확 매칭, ?swift-version=4.0은 매칭 실패(303).
        try await withManifestController { app in
            try await app.test(.GET, "demo/example/1.0.0/Package.swift?swift-version=4", headers: ["Accept": Self.swiftAccept]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentDisposition), "attachment; filename=\"Package@swift-4.swift\"")
                XCTAssertTrue(res.body.string.contains("swift-tools-version:4.0"))
            }
            try await app.test(.GET, "demo/example/1.0.0/Package.swift?swift-version=4.0", headers: ["Accept": Self.swiftAccept]) { res async in
                XCTAssertEqual(res.status, .seeOther)
                XCTAssertEqual(res.headers.first(name: .location), "https://registry.test/demo/example/1.0.0/Package.swift")
            }
        }
    }

    // MARK: - 303 fallback

    func testUnmatchedSwiftVersionRedirectsToDefault() async throws {
        try await withManifestController { app in
            try await app.test(.GET, "demo/example/1.0.0/Package.swift?swift-version=5.11", headers: ["Accept": Self.swiftAccept]) { res async in
                XCTAssertEqual(res.status, .seeOther)
                XCTAssertEqual(res.headers.first(name: .location), "https://registry.test/demo/example/1.0.0/Package.swift")
                XCTAssertEqual(res.body.string, "")
            }
        }
    }

    // MARK: - yanked / not found / 표현

    func testYankedReleaseManifestReturns410() async throws {
        try await withManifestController { app in
            try await app.test(.GET, "demo/example/1.0.1/Package.swift", headers: ["Accept": Self.swiftAccept]) { res async in
                XCTAssertEqual(res.status, .gone)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testManifestVersionNotFound() async throws {
        try await withManifestController { app in
            try await app.test(.GET, "demo/example/9.9.9/Package.swift", headers: ["Accept": Self.swiftAccept]) { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testManifestRejectsNonSwiftRepresentation() async throws {
        try await withManifestController { app in
            // JSON만 수용 → swift 매니페스트 엔드포인트는 415.
            try await app.test(.GET, "demo/example/1.0.0/Package.swift", headers: ["Accept": "application/vnd.swift.registry.v1+json"]) { res async in
                XCTAssertEqual(res.status, .unsupportedMediaType)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }
}
