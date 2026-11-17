@testable import RegistryAPI
import Foundation
import XCTest

final class OperatorLoginContextTests: XCTestCase {
    func testLoginContextCannotMoveToAnotherOperatorHostOrVersion() throws {
        let origin = try OperatorOrigin("https://admin.example.com", production: true)
        let value = OperatorLoginContext(origin: origin)
        let data = try JSONEncoder().encode(value)
        let restored = try JSONDecoder().decode(OperatorLoginContext.self, from: data)
        XCTAssertTrue(restored.matches(origin))
        XCTAssertFalse(restored.matches(try OperatorOrigin("https://console.example.com", production: true)))
        let unknown = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8)
        XCTAssertFalse(try JSONDecoder().decode(OperatorLoginContext.self, from: unknown).matches(origin))
        XCTAssertFalse(restored.matches(origin, now: restored.issuedAt.addingTimeInterval(-1)))
        XCTAssertFalse(restored.matches(origin, now: restored.expiresAt))
    }
}
