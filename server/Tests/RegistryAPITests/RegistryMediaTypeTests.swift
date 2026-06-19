import XCTest
@testable import RegistryAPI

final class RegistryMediaTypeTests: XCTestCase {
    private func accept(_ suffixes: Set<RegistrySuffix>) -> RegistryNegotiation {
        .acceptable(RegistryAccept(suffixes: suffixes))
    }
    private let all = Set(RegistrySuffix.allCases)

    func testNegotiatesV1Suffixes() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json"]), accept([.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+swift"]), accept([.swift]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+zip"]), accept([.zip]))
    }

    func testKeepsAllOfferedSuffixesAsCandidates() {
        // 여러 suffix 제시 → 후보로 모두 보존(엔드포인트가 자신의 표현 선택).
        XCTAssertEqual(
            RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json, application/vnd.swift.registry.v1+swift"]),
            accept([.json, .swift]))
    }

    func testBareRegistryDefaultsToJSON() {
        // SE-0292 ABNF: suffix 생략 → JSON 기본(모든 표현 허용 아님). manifest(+swift) 엔드포인트는 415.
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry"]), accept([.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1"]), accept([.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry+swift"]), accept([.swift]))
    }

    func testConcreteResponseMediaTypes() {
        // 각 표현의 실제 응답 Content-Type으로도 협상 가능(archive·manifest 라우트가 406이 아니어야).
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/json"]), accept([.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/zip"]), accept([.zip]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["text/x-swift"]), accept([.swift]))
    }

    func testTypeWildcardsCoverMatchingResponseTypes() {
        // `*/*` → 전체. `application/*` → JSON·ZIP(application 응답)만, swift(text/x-swift)는 제외.
        // `text/*` → swift만.
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["*/*"]), accept(all))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/*"]), accept([.json, .zip]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["text/*"]), accept([.swift]))
    }

    func testUnknownSuffixNotAcceptable() {
        // v1+xml: 버전은 OK지만 정의된 표현이 아님 → 406(어떤 표현과도 호환 안 됨).
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+xml"]), .notAcceptable)
        // 단, 호환 표현이 함께 제시되면 그 표현으로 협상.
        XCTAssertEqual(
            RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+xml, application/vnd.swift.registry.v1+json"]),
            accept([.json]))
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
            accept([.json]))
    }

    func testQualityZeroNotAcceptable() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=0"]), .notAcceptable)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v2+json;q=0"]), .notAcceptable)
    }

    func testWildcardQualityZeroNotAcceptable() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["*/*;q=0"]), .notAcceptable)
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/*;q=0"]), .notAcceptable)
    }

    func testSpecificExclusionBeatsWildcard() {
        // `application/json;q=0, */*`: 구체적 q=0 배제가 전체 와일드카드보다 우선(RFC 7231 §5.3.2).
        // JSON만 빠지고 나머지(swift·zip)는 `*/*`로 허용.
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/json, */*;q=0"]), accept([.json]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/json;q=0, */*"]), accept([.swift, .zip]))
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=0, */*"]), accept([.swift, .zip]))
    }

    func testTypeWildcardExclusionBeatsFullWildcard() {
        // `*/*, application/*;q=0`: 더 구체적인 타입 와일드카드 q=0이 application 응답(JSON·ZIP)을
        // 배제하고, swift(text/x-swift)는 `*/*`로 여전히 허용.
        let result = RegistryNegotiation.negotiate(accept: ["*/*, application/*;q=0"])
        XCTAssertEqual(result, accept([.swift]))
        if case .acceptable(let a) = result {
            XCTAssertFalse(a.accepts(.json)); XCTAssertFalse(a.accepts(.zip)); XCTAssertTrue(a.accepts(.swift))
        }
        // 전체 와일드카드 q=0은 구체적 positive에 밀린다.
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["*/*;q=0, application/vnd.swift.registry.v1+json"]), accept([.json]))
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

    func testCaseInsensitive() {
        XCTAssertEqual(RegistryNegotiation.negotiate(accept: ["APPLICATION/VND.SWIFT.REGISTRY.V1+JSON"]), accept([.json]))
    }

    func testRegistryAcceptHelper() {
        XCTAssertTrue(RegistryAccept.any.accepts(.json))
        XCTAssertTrue(RegistryAccept.any.accepts(.swift))
        XCTAssertTrue(RegistryAccept(suffixes: [.json, .swift]).accepts(.swift))
        XCTAssertFalse(RegistryAccept(suffixes: [.json]).accepts(.zip))
    }
}
