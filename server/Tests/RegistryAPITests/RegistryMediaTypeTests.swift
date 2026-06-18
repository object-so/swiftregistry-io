import XCTest
@testable import RegistryAPI

final class RegistryMediaTypeTests: XCTestCase {
    func testNegotiatesSupportedV1() {
        let result = RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+json"])
        XCTAssertEqual(result, .acceptable(RegistryMediaType(apiVersion: 1, suffix: .json)))
    }

    func testParsesSwiftAndZipSuffix() {
        XCTAssertEqual(
            RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+swift"]),
            .acceptable(RegistryMediaType(apiVersion: 1, suffix: .swift)))
        XCTAssertEqual(
            RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+zip"]),
            .acceptable(RegistryMediaType(apiVersion: 1, suffix: .zip)))
    }

    func testBareRegistryTypeDefaultsToV1NoSuffix() {
        XCTAssertEqual(
            RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry"]),
            .acceptable(RegistryMediaType(apiVersion: 1, suffix: nil)))
    }

    func testUnsupportedVersion() {
        XCTAssertEqual(
            RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v2+json"]),
            .unsupportedVersion(2))
    }

    func testPrefersAcceptableV1OverUnsupported() {
        // 클라이언트가 v2와 v1을 모두 수용하면 v1을 선택한다.
        let result = RegistryMediaType.negotiate(accept: [
            "application/vnd.swift.registry.v2+json, application/vnd.swift.registry.v1+json"
        ])
        XCTAssertEqual(result, .acceptable(RegistryMediaType(apiVersion: 1, suffix: .json)))
    }

    func testAbsentForNonRegistryAccept() {
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["application/json"]), .absent)
        XCTAssertEqual(RegistryMediaType.negotiate(accept: ["*/*"]), .absent)
        XCTAssertEqual(RegistryMediaType.negotiate(accept: []), .absent)
    }

    func testIgnoresParametersAndCase() {
        XCTAssertEqual(
            RegistryMediaType.negotiate(accept: ["APPLICATION/VND.SWIFT.REGISTRY.V1+JSON; q=1.0"]),
            .acceptable(RegistryMediaType(apiVersion: 1, suffix: .json)))
    }

    func testUnrecognizedSuffixParsesAsNil() {
        // 미들웨어는 버전만 강제한다 — 인식 못한 suffix는 nil(엔드포인트가 판단).
        XCTAssertEqual(
            RegistryMediaType.negotiate(accept: ["application/vnd.swift.registry.v1+xml"]),
            .acceptable(RegistryMediaType(apiVersion: 1, suffix: nil)))
    }
}
