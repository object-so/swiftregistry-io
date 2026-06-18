import XCTest
@testable import RegistryAPI

final class RegistryMediaTypeTests: XCTestCase {
    private func mt(_ version: Int, _ suffix: RegistryMediaType.SuffixRequest) -> RegistryMediaType.Negotiation {
        .acceptable(RegistryMediaType(apiVersion: version, suffix: suffix))
    }

    func testNegotiatesSupportedV1Suffixes() {
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+json"]), mt(1, .known(.json)))
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+swift"]), mt(1, .known(.swift)))
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+zip"]), mt(1, .known(.zip)))
    }

    func testBareAndUnversionedSuffix() {
        // bare → v1, 미지정.
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry"]), mt(1, .unspecified))
        // 버전 없는 suffix → v1 암묵 + 그 suffix.
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry+swift"]), mt(1, .known(.swift)))
    }

    func testUnrecognizedSuffixPreserved() {
        // +xml 은 bare와 구분되어 .unknown 으로 보존(핸들러가 거부).
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+xml"]), mt(1, .unknown("xml")))
    }

    func testUnsupportedVersion() {
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v2+json"]), .unsupportedVersion(2))
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v10+json"]), .unsupportedVersion(10))
    }

    func testMalformedVersion() {
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.vx+json"]), .malformed)
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v+json"]), .malformed)
    }

    func testPrefersAcceptableV1OverProblem() {
        XCTAssertEqual(
            RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v2+json, application/vnd.swift.registry.v1+json"]),
            mt(1, .known(.json)))
    }

    func testQualityZeroIsNotAcceptable() {
        // q=0 → 해당 표현 비수용(406), 미지원 버전 경로로 새지 않음.
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=0"]), .notAcceptable)
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v2+json;q=0"]), .notAcceptable)
        // q>0 은 정상 수용.
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=1.0"]), mt(1, .known(.json)))
    }

    func testAbsentForNonRegistryAccept() {
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/json"]), .absent)
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["*/*"]), .absent)
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/vnd.swift.registryfoo"]), .absent)
        XCTAssertEqual(RegistryMediaType.negotiate(accept: []), .absent)
    }

    func testCaseInsensitive() {
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["APPLICATION/VND.SWIFT.REGISTRY.V1+JSON"]), mt(1, .known(.json)))
    }

    func testAcceptsSuffixHelper() {
        XCTAssertTrue(RegistryMediaType(apiVersion: 1, suffix: .unspecified).accepts(.json))
        XCTAssertTrue(RegistryMediaType(apiVersion: 1, suffix: .known(.json)).accepts(.json))
        XCTAssertFalse(RegistryMediaType(apiVersion: 1, suffix: .known(.zip)).accepts(.json))
        XCTAssertFalse(RegistryMediaType(apiVersion: 1, suffix: .unknown("xml")).accepts(.json))
    }
}
