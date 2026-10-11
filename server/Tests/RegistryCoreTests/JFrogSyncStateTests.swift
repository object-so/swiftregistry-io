import XCTest
@testable import RegistryCore

final class JFrogSyncStateTests: XCTestCase {
    func testEveryTransition() throws {
        for from in JFrogSyncState.allCases {
            for to in JFrogSyncState.allCases {
                if (from == .idle && to == .queued) || (from == .queued && to == .running) || (from == .running && to == .stubComplete) {
                    XCTAssertEqual(try from.transitioning(to: to), to)
                } else {
                    XCTAssertThrowsError(try from.transitioning(to: to))
                }
            }
        }
        XCTAssertEqual(String(data: try JSONEncoder().encode(JFrogSyncState.stubComplete), encoding: .utf8), "\"stub-complete\"")
    }
}
