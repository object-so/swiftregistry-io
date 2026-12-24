import Foundation
import Testing
@testable import RegistryCore

struct JFrogSyncStateTests {
    @Test func everyTransition() throws {
        for from in JFrogSyncState.allCases {
            for to in JFrogSyncState.allCases {
                if (from == .idle && to == .queued) || (from == .queued && to == .running) || (from == .running && to == .stubComplete) {
                    #expect(try from.transitioning(to: to) == to)
                } else {
                    #expect(throws: (any Error).self) { try from.transitioning(to: to) }
                }
            }
        }
        #expect(try String(data: JSONEncoder().encode(JFrogSyncState.stubComplete), encoding: .utf8) == "\"stub-complete\"")
    }
}
