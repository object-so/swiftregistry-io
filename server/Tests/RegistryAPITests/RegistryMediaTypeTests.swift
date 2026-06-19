import XCTest
@testable import RegistryAPI

final class RegistryMediaTypeTests: XCTestCase {
    private func accept(_ any: Bool, _ suffixes: Set<RegistrySuffix>) -> RegistryNegotiation {
        .acceptable(RegistryAccept(acceptsAnySuffix: any, suffixes: suffixes))
    }

    func testNegotiatesV1Suffixes() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json"]), accept(false, [.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+swift"]), accept(false, [.swift]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+zip"]), accept(false, [.zip]))
    }

    func testKeepsAllOfferedSuffixesAsCandidates() {
        // 여러 suffix 제시 → 후보로 모두 보존(엔드포인트가 자신의 표현 선택).
        XCTAssertEqual(
            RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json, application/vnd.swift.registry.v1+swift"]),
            accept(false, [.json, .swift]))
    }

    func testBareRegistryDefaultsToJSON() {
        // SE-0292 ABNF: suffix 생략 → JSON 기본(모든 표현 허용 아님). manifest(+swift) 엔드포인트는 415.
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry"]), accept(false, [.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1"]), accept(false, [.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry+swift"]), accept(false, [.swift]))
    }

    func testConcreteResponseMediaTypes() {
        // 각 표현의 실제 응답 Content-Type으로도 협상 가능(archive·manifest 라우트가 406이 아니어야).
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/json"]), accept(false, [.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/zip"]), accept(false, [.zip]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["text/x-swift"]), accept(false, [.swift]))
        // 명시 수용은 하위 우선순위 와일드카드 배제(*/*;q=0)를 이긴다(406 아님).
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/json, */*;q=0"]), accept(false, [.json]))
    }

    func testTypeWildcardsCoverMatchingResponseTypes() {
        // `*/*` → 전체. `application/*` → JSON·ZIP(application 응답)만, swift(text/x-swift)는 제외.
        // `text/*` → swift만.
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["*/*"]), accept(true, []))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/*"]), accept(false, [.json, .zip]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["text/*"]), accept(false, [.swift]))
        if case .acceptable(let a) = RegistryNegotiation.negotiate(accept: ["application/*"]) {
            XCTAssertTrue(a.accepts(.json)); XCTAssertTrue(a.accepts(.zip)); XCTAssertFalse(a.accepts(.swift))
        }
    }

    func testUnknownSuffixAcceptsNothing() {
        // v1+xml: 버전은 OK지만 정의된 표현이 아님 → 어떤 suffix도 허용하지 않음(핸들러 415).
        let result = RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+xml"])
        XCTAssertEqual(result, accept(false, []))
        if case .acceptable(let a) = result {
            XCTAssertFalse(a.accepts(.json))
            XCTAssertFalse(a.accepts(.swift))
        }
    }

    func testUnsupportedVersion() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v2+json"]), .unsupportedVersion(2))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v10+json"]), .unsupportedVersion(10))
    }

    func testMalformedVersion() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.vx+json"]), .malformed)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v+json"]), .malformed)
        // 선행 0·음수 등 형식 위반은 415가 아니라 400(malformed).
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v01+json"]), .malformed)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v-1+json"]), .malformed)
    }

    func testPrefersAcceptableOverProblem() {
        XCTAssertEqual(
            RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v2+json, application/vnd.swift.registry.v1+json"]),
            accept(false, [.json]))
    }

    func testQualityZeroNotAcceptable() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=0"]), .notAcceptable)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v2+json;q=0"]), .notAcceptable)
    }

    func testWildcardQualityZeroNotAcceptable() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["*/*;q=0"]), .notAcceptable)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/*;q=0"]), .notAcceptable)
    }

    func testTrulyAbsentAcceptDefaults() {
        // Accept 헤더 부재(토큰 없음)만 기본 v1으로 서빙한다.
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: []), .absent)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: [""]), .absent)
    }

    func testIncompatibleExplicitAcceptNotAcceptable() {
        // 명시적이지만 어떤 표현과도 호환되지 않는 Accept → 406(기본 서빙 아님).
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["text/html"]), .notAcceptable)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["image/png"]), .notAcceptable)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registryfoo"]), .notAcceptable)
    }

    func testExplicitExclusionBeatsWildcard() {
        // `application/json;q=0, */*`: 구체적 q=0 배제가 와일드카드보다 우선(RFC 7231 §5.3.2).
        let viaJSON = RegistryNegotiation.negotiate(accept: ["application/json;q=0, */*"])
        XCTAssertEqual(viaJSON, .acceptable(RegistryAccept(acceptsAnySuffix: true, suffixes: [], excluded: [.json])))
        if case .acceptable(let a) = viaJSON {
            XCTAssertFalse(a.accepts(.json))     // 명시 배제
            XCTAssertTrue(a.accepts(.swift))     // 와일드카드로 여전히 허용
        }
        // 레지스트리 vnd 타입의 q=0 배제도 동일.
        let viaRegistry = RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=0, */*"])
        XCTAssertEqual(viaRegistry, .acceptable(RegistryAccept(acceptsAnySuffix: true, suffixes: [], excluded: [.json])))
    }

    func testCaseInsensitive() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["APPLICATION/VND.SWIFT.REGISTRY.V1+JSON"]), accept(false, [.json]))
    }

    func testRegistryAcceptHelper() {
        XCTAssertTrue(RegistryAccept.any.accepts(.json))
        XCTAssertTrue(RegistryAccept(acceptsAnySuffix: false, suffixes: [.json, .swift]).accepts(.swift))
        XCTAssertFalse(RegistryAccept(acceptsAnySuffix: false, suffixes: [.json]).accepts(.zip))
    }
}
