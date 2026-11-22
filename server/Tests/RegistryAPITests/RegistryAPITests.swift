import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore
import RegistryTestSupport

/// SE-0292 §4.1/§4.2 읽기 라우트를 DB 없이 검증한다(InMemoryPackageQuery + ReadFixtures + 고정 base URL).
/// 운영과 동일하게 problem 렌더러는 앱 전역, 협상은 레지스트리 그룹에 둔 뒤 PackageController를 마운트한다.
final class RegistryAPITests: XCTestCase {
    private static let baseURL = "https://registry.test"
    private static let registryAccept = "application/vnd.swift.registry.v1+json"

    private func withPackageController(
        query: any PackageQuery = ReadFixtures.query,
        baseURL: String? = RegistryAPITests.baseURL,
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.packageQueryFactory = { _ in query }   // DI 주입 — DB 없음.
            if let baseURL { app.registryBaseURL = baseURL }  // nil이면 요청 파생(테스트 env).
            let registry = RegistryRouting.group(app)
            try registry.register(collection: PackageController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func decodeJSON(_ body: ByteBuffer) throws -> [String: Any] {
        let data = Data(buffer: body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - §4.1 목록

    func testListReleasesBodyShape() async throws {
        try await withPackageController { app in
            try await app.test(.GET, "demo/example", headers: ["Accept": Self.registryAccept]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")

                let json = try self.decodeJSON(res.body)
                XCTAssertEqual(Set(json.keys), ["releases", "metadata"])
                let releases = try XCTUnwrap(json["releases"] as? [String: Any])
                // 픽스처 4개 릴리스 모두(yanked 포함) 버전 키로 존재.
                XCTAssertEqual(Set(releases.keys), ["1.0.0", "1.0.1", "1.1.0", "2.0.0-rc.1"])

                // 비-yanked: url만, problem 키 없음.
                let live = try XCTUnwrap(releases["1.0.0"] as? [String: Any])
                XCTAssertEqual(live["url"] as? String, "https://registry.test/demo/example/1.0.0")
                XCTAssertNil(live["problem"])

                // yanked(1.0.1): inline problem 410.
                let yanked = try XCTUnwrap(releases["1.0.1"] as? [String: Any])
                XCTAssertEqual(yanked["url"] as? String, "https://registry.test/demo/example/1.0.1")
                let problem = try XCTUnwrap(yanked["problem"] as? [String: Any])
                XCTAssertEqual(problem["status"] as? Int, 410)
                XCTAssertEqual(problem["title"] as? String, "Gone")
                // 인라인 problem은 슬림 형태 {status,title,detail}만 — 전역 problem+json의 type/instance 제외.
                XCTAssertEqual(Set(problem.keys), ["status", "title", "detail"])

                // 와이어 순서는 precedence 내림차순을 보존한다(원시 바이트의 키 위치로 확인).
                let raw = res.body.string
                func pos(_ v: String) -> Int { raw.range(of: "\"\(v)\"")?.lowerBound.utf16Offset(in: raw) ?? -1 }
                XCTAssertTrue(pos("2.0.0-rc.1") < pos("1.1.0") && pos("1.1.0") < pos("1.0.1") && pos("1.0.1") < pos("1.0.0"), "releases not in descending order: \(raw)")
            }
        }
    }

    func testListMetadataReturnsCanonicalIdentityIncludingEmptyAndAlias() async throws {
        let empty = InMemoryPackageQuery(packages: [
            .init(scope: "demo", name: "empty", canonicalURL: "https://example.test/empty", releases: [])
        ])
        try await withPackageController(query: empty) { app in
            for path in ["demo/empty", "DeMo/EmPtY", "demo/empty.json"] {
                try await app.test(.GET, path, headers: ["Accept": Self.registryAccept]) { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let json = try self.decodeJSON(res.body)
                    XCTAssertEqual((json["metadata"] as? [String: Any])?["id"] as? String, "demo.empty")
                    XCTAssertEqual((json["releases"] as? [String: Any])?.count, 0)
                }
            }
        }
        try await withPackageController { app in
            try await app.test(.GET, "DeMo/ExAmPlE", headers: ["Accept": Self.registryAccept]) { res async throws in
                let json = try self.decodeJSON(res.body)
                XCTAssertEqual((json["metadata"] as? [String: Any])?["id"] as? String, "demo.example")
                XCTAssertEqual((json["releases"] as? [String: Any])?.count, 4)
            }
        }
    }

    func testListReleasesLatestVersionLink() async throws {
        try await withPackageController { app in
            try await app.test(.GET, "demo/example", headers: ["Accept": Self.registryAccept]) { res async in
                // latest = non-yanked 최고 precedence(prerelease 포함) = 2.0.0-rc.1.
                let link = res.headers.first(name: .link)
                XCTAssertEqual(link, "<https://github.com/demo/example>; rel=\"canonical\", <https://registry.test/demo/example/2.0.0-rc.1>; rel=\"latest-version\"")
                // 목록은 MUTABLE — immutable 금지.
                let cacheControl = res.headers.first(name: .cacheControl) ?? ""
                XCTAssertFalse(cacheControl.contains("immutable"))
                XCTAssertEqual(cacheControl, "public, no-cache, must-revalidate")
            }
        }
    }

    private func assertRepositoryLinks(mapping: String? = nil, urls: [String] = [], yankedURLs: [String] = [],
                                       expected: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        func metadata(_ urls: [String]) throws -> ReleaseMetadata {
            let data = try JSONSerialization.data(withJSONObject: ["repositoryURLs": urls])
            return ReleaseMetadata(rawJSON: String(decoding: data, as: UTF8.self))
        }
        let query = InMemoryPackageQuery(packages: [
            .init(scope: "demo", name: "links", canonicalURL: mapping, releases: [
                .init(version: "1.0.0", isYanked: false, createdAt: .distantPast, sourceArchive: nil,
                      manifests: [], metadata: try metadata(urls)),
                .init(version: "2.0.0", isYanked: true, createdAt: .distantPast, sourceArchive: nil,
                      manifests: [], metadata: try metadata(yankedURLs))
            ])
        ])
        try await withPackageController(query: query) { app in
            try await app.test(.GET, "demo/links", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .ok, file: file, line: line)
                let members = expected + ["<https://registry.test/demo/links/1.0.0>; rel=\"latest-version\""]
                XCTAssertEqual(res.headers[.link], [members.joined(separator: ", ")], file: file, line: line)
            }
        }
    }

    func testListRepositoryMappingOnlyCanonical() async throws {
        try await assertRepositoryLinks(mapping: "https://example.com/source", expected: [
            "<https://example.com/source>; rel=\"canonical\""
        ])
    }

    func testListRepositoryMetadataOnlyAlternatesWithoutCanonical() async throws {
        // 게시자 metadata는 신뢰된 매핑이 아니므로 HTTPS도 canonical로 승격하지 않는다.
        try await assertRepositoryLinks(urls: ["ssh://git@github.com:mona/LinkedList.git", "https://example.com/source", "git://example.com/source", "http://example.com/source"], expected: [
            "<ssh://git@github.com:mona/LinkedList.git>; rel=\"alternate\"",
            "<https://example.com/source>; rel=\"alternate\"",
            "<git://example.com/source>; rel=\"alternate\"",
            "<http://example.com/source>; rel=\"alternate\""
        ])
    }

    func testListRepositoryMappingWinsAndDeduplicates() async throws {
        try await assertRepositoryLinks(mapping: "https://example.com/source", urls: [
            "https://example.com/other", "https://example.com/source", "https://example.com/other"
        ], expected: [
            "<https://example.com/source>; rel=\"canonical\"",
            "<https://example.com/other>; rel=\"alternate\""
        ])
    }

    func testListRepositoryIgnoresYankedLatestMetadata() async throws {
        // 안전한 metadata도 서버 관리 매핑이 아니므로 alternate로만 출력한다.
        try await assertRepositoryLinks(urls: ["https://example.com/live"], yankedURLs: ["https://example.com/yanked"], expected: [
            "<https://example.com/live>; rel=\"alternate\""
        ])
    }

    func testListRepositoryRejectsUnsafeURLs() async throws {
        let forbidden = ["<", ">", ",", ";", " ", "\t", "\r", "\n", "\u{7f}", "\u{85}", "\u{a0}"]
        let invalid = forbidden.map { "https://example.com/a" + $0 + "b" }
        // 안전한 metadata도 서버 관리 매핑이 아니므로 alternate로만 출력한다.
        try await assertRepositoryLinks(urls: invalid + ["file:///tmp/repo", "javascript:alert(1)", "https://", "https://example.com/safe"], expected: [
            "<https://example.com/safe>; rel=\"alternate\""
        ])
        try await assertRepositoryLinks(mapping: "https://example.com/a\r\nInjected:yes", expected: [])
    }

    func testListRepositoryAbsentPreservesLatestVersion() async throws {
        try await assertRepositoryLinks(expected: [])
    }

    func testListRepositoryAlternatesLimitedToEight() async throws {
        let urls = (0..<10).map { "ssh://example.com/repo\($0)" }
        try await assertRepositoryLinks(urls: urls, expected: urls.prefix(8).map { "<\($0)>; rel=\"alternate\"" })
    }

    func testListReleasesPackageNotFound() async throws {
        try await withPackageController { app in
            try await app.test(.GET, "demo/missing", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
        }
    }

    // MARK: - §4.2 메타데이터

    func testJSONMetadataCanAddressPrereleaseEndingInZip() async throws {
        let query = InMemoryPackageQuery(packages: [
            .init(scope: "demo", name: "suffix", canonicalURL: "https://example.test/demo/suffix", releases: [
                .init(version: "1.2.0-rc.zip", isYanked: false, createdAt: ReadFixtures.timestamp(0),
                      sourceArchive: nil, manifests: [])
            ])
        ])
        try await withPackageController(query: query) { app in
            try await app.test(.GET, "demo/suffix/1.2.0.zip", headers: ["Accept": "application/json"]) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            for accept in ["application/vnd.swift.registry.v1+json", "application/json"] {
                try await app.test(.GET, "demo/suffix/1.2.0-rc.zip", headers: ["Accept": accept]) { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let json = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any]
                    XCTAssertEqual(json?["version"] as? String, "1.2.0-rc.zip")
                }
            }
        }
    }

    func testReleaseMetadataBody() async throws {
        try await withPackageController { app in
            try await app.test(.GET, "demo/example/1.0.0", headers: ["Accept": Self.registryAccept]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/json")

                let json = try self.decodeJSON(res.body)
                XCTAssertEqual(Set(json.keys), ["id", "version", "resources", "metadata", "publishedAt"])
                XCTAssertEqual(json["id"] as? String, "demo.example")
                XCTAssertEqual(json["version"] as? String, "1.0.0")
                XCTAssertNotNil(json["metadata"] as? [String: Any])  // {} 빈 객체.
                // publishedAt = 픽스처 created_at(ISO 8601).
                XCTAssertEqual(json["publishedAt"] as? String, RegistryResponseFactory.iso8601String(ReadFixtures.timestamp(0)))
                // SwiftPM 디코더처럼 소수 초를 받지 않는 파서로 읽혀야 한다(#535).
                XCTAssertNotNil(ISO8601DateFormatter().date(from: try XCTUnwrap(json["publishedAt"] as? String)))
                XCTAssertEqual(RegistryResponseFactory.iso8601String(Date(timeIntervalSince1970: 1.742)), "1970-01-01T00:00:01Z")

                let resources = try XCTUnwrap(json["resources"] as? [[String: Any]])
                let resource = try XCTUnwrap(resources.first)
                XCTAssertEqual(resource["name"] as? String, "source-archive")
                XCTAssertEqual(resource["type"] as? String, "application/zip")
                // 아카이브 체크섬은 본문 resources[].checksum으로 전달(Digest 헤더 아님).
                XCTAssertEqual(resource["checksum"] as? String, String(repeating: "a", count: 64))
                XCTAssertNil(resource["byteSize"])  // §4.2 본문 필드 아님.

                // 메타데이터 응답에는 표현 다이제스트가 아닌 archive Digest를 달지 않는다(§4.4 zip 응답에).
                XCTAssertNil(res.headers.first(name: "Digest"))

                // 릴리스 상태가 달라질 수 있으므로 캐시 재사용 전에 재검증한다.
                let cacheControl = res.headers.first(name: .cacheControl) ?? ""
                XCTAssertFalse(cacheControl.contains("immutable"))
                XCTAssertEqual(cacheControl, "public, no-cache, must-revalidate")
            }
        }
    }

    func testReleaseMetadataNeighborLinks() async throws {
        try await withPackageController { app in
            // 1.1.0: successor = 2.0.0-rc.1, predecessor = 1.0.0(1.0.1은 yanked라 제외), latest = 2.0.0-rc.1.
            try await app.test(.GET, "demo/example/1.1.0", headers: ["Accept": Self.registryAccept]) { res async in
                let link = res.headers.first(name: .link) ?? ""
                XCTAssertTrue(link.contains("<https://registry.test/demo/example/2.0.0-rc.1>; rel=\"latest-version\""))
                XCTAssertTrue(link.contains("<https://registry.test/demo/example/2.0.0-rc.1>; rel=\"successor-version\""))
                XCTAssertTrue(link.contains("<https://registry.test/demo/example/1.0.0>; rel=\"predecessor-version\""))
                // yanked 형제(1.0.1)로는 절대 유도하지 않는다.
                XCTAssertFalse(link.contains("/demo/example/1.0.1"))
            }
        }
    }

    func testReadRoutesAcceptJSONExtension() async throws {
        // SE-0292: JSON 엔드포인트는 경로에 `.json` 표현 확장자를 허용한다.
        try await withPackageController { app in
            try await app.test(.GET, "demo/example.json", headers: ["Accept": Self.registryAccept]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try self.decodeJSON(res.body)
                XCTAssertEqual(Set((json["releases"] as? [String: Any] ?? [:]).keys), ["1.0.0", "1.0.1", "1.1.0", "2.0.0-rc.1"])
            }
            try await app.test(.GET, "demo/example/1.0.0.json", headers: ["Accept": Self.registryAccept]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try self.decodeJSON(res.body)
                XCTAssertEqual(json["version"] as? String, "1.0.0")
            }
        }
    }

    func testConfiguredBaseURLValidation() throws {
        // 절대 http(s) origin은 통과(끝 슬래시/경로 제거, port 보존), 스킴 누락·비http·userinfo·경로·
        // query·fragment는 거부.
        XCTAssertEqual(try RegistryBaseURL.validated("https://registry.test/"), "https://registry.test")
        XCTAssertEqual(try RegistryBaseURL.validated("http://localhost:8080"), "http://localhost:8080")
        for bad in [
            "registry.swiftregistry.io", "ftp://registry.test", "", "/relative/path",
            "https://token@registry.test", "https://registry.test/base", "https://registry.test?x=1",
            "https://registry.test#frag",
            // percent-decode 후 host에 CRLF가 들어가는 값(헤더 인젝션) 거부.
            "https://registry.test%0d%0a.evil",
            // 범위 밖 포트 거부.
            "https://registry.test:99999", "https://registry.test:0",
        ] {
            XCTAssertThrowsError(try RegistryBaseURL.validated(bad), "should reject '\(bad)'")
        }
        // 운영(requireHTTPS)에서는 평문 http origin을 거부, 개발에서는 허용.
        XCTAssertThrowsError(try RegistryBaseURL.validated("http://registry.test", requireHTTPS: true))
        XCTAssertEqual(try RegistryBaseURL.validated("https://registry.test", requireHTTPS: true), "https://registry.test")
        XCTAssertEqual(try RegistryBaseURL.validated("http://localhost:8080", requireHTTPS: false), "http://localhost:8080")
    }

    func testMetadataJSONExtensionForPrerelease() async throws {
        // `2.0.0-rc.1.json`은 그 자체로 유효 SemVer지만 그런 릴리스는 없음 → strip 후 2.0.0-rc.1로 조회.
        try await withPackageController { app in
            try await app.test(.GET, "demo/example/2.0.0-rc.1.json", headers: ["Accept": Self.registryAccept]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try self.decodeJSON(res.body)
                XCTAssertEqual(json["version"] as? String, "2.0.0-rc.1")
            }
        }
    }

func testReleaseMetadataYankedReturns410() async throws {
        try await withPackageController { app in
            try await app.test(.GET, "demo/example/1.0.1", headers: ["Accept": Self.registryAccept]) { res async throws in
                XCTAssertEqual(res.status, .gone)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                let json = try self.decodeJSON(res.body)
                XCTAssertEqual(json["status"] as? Int, 410)
                XCTAssertEqual(json["title"] as? String, "Gone")
                // 410에는 immutable 캐시를 달지 않는다.
                XCTAssertNil(res.headers.first(name: .cacheControl))
            }
        }
    }

    func testReleaseMetadataVersionNotFound() async throws {
        try await withPackageController { app in
            try await app.test(.GET, "demo/example/9.9.9", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testReleaseMetadataInvalidVersionReturns400() async throws {
        try await withPackageController { app in
            try await app.test(.GET, "demo/example/not-a-version", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .badRequest)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    // MARK: - 표현(suffix) 강제

    func testNonJSONRepresentationRejected() async throws {
        try await withPackageController { app in
            // zip만 수용 → JSON 엔드포인트는 415(협상 자체는 v1 통과).
            try await app.test(.GET, "demo/example", headers: ["Accept": "application/vnd.swift.registry.v1+zip"]) { res async in
                XCTAssertEqual(res.status, .unsupportedMediaType)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    // MARK: - base URL 파생(REGISTRY_BASE_URL 미설정)

    func testRequestDerivedBaseURLFromHost() async throws {
        // 미설정 + 테스트 env → 요청 Host로 파생(검증된 reg-name). 운영은 fail-closed(별도 경로).
        try await withPackageController(baseURL: nil) { app in
            try await app.test(.GET, "demo/example/1.0.0", headers: ["Accept": Self.registryAccept, "Host": "registry.derived"]) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try self.decodeJSON(res.body)
                // Link의 절대 URL이 파생 Host를 쓴다.
                let link = res.headers.first(name: .link) ?? ""
                XCTAssertTrue(link.contains("https://registry.derived/demo/example/"), "link=\(link)")
                XCTAssertEqual(json["id"] as? String, "demo.example")
            }
        }
    }

    func testUnsafeHostRejected() async throws {
        // 미설정 파생 경로에서 reg-name 위반 Host(언더스코어)는 거부(헤더 인젝션/캐시 오염 방지).
        try await withPackageController(baseURL: nil) { app in
            try await app.test(.GET, "demo/example", headers: ["Accept": Self.registryAccept, "Host": "bad_host"]) { res async in
                XCTAssertEqual(res.status, .badRequest)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    // MARK: - 전부 yanked → latest Link 생략

    func testAllYankedOmitsLatestLink() async throws {
        let allYanked = InMemoryPackageQuery(packages: [
            InMemoryPackageQuery.PackageFixture(
                scope: "demo", name: "gone", canonicalURL: "https://github.com/demo/gone",
                releases: [
                    .init(version: "1.0.0", isYanked: true, createdAt: ReadFixtures.timestamp(0), sourceArchive: nil,
                          manifests: [.init(swiftToolsVersion: nil, filename: "Package.swift", content: "// swift-tools-version:5.9\n")])
                ])
        ])
        try await withPackageController(query: allYanked) { app in
            try await app.test(.GET, "demo/gone", headers: ["Accept": Self.registryAccept]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers[.link], ["<https://github.com/demo/gone>; rel=\"canonical\""])  // latest-version은 생략, 매핑은 유지.
            }
        }
    }
}
