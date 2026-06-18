import XCTest
@testable import RegistryCore

final class RegistryCoreTests: XCTestCase {
    func testVersionIsNonEmpty() {
        XCTAssertFalse(SwiftRegistry.version.isEmpty)
    }

    func testHealthResponseDefaults() {
        let health = HealthResponse()
        XCTAssertEqual(health.status, "ok")
        XCTAssertEqual(health.version, SwiftRegistry.version)
    }

    func testReadyResponseRoundTrips() throws {
        let ready = ReadyResponse(status: "ready", checks: ["database": "ok"])
        let data = try JSONEncoder().encode(ready)
        let decoded = try JSONDecoder().decode(ReadyResponse.self, from: data)
        XCTAssertEqual(decoded, ready)
    }
}
