import Foundation
import Testing
import RegistryCore
@testable import RegistryAPI

@Suite struct PublicIncidentSnapshotTests {
    @Test func packagedHistoryStartsEmpty() {
        guard case let .available(feed) = PublicIncidentSnapshot.bundled else {
            Issue.record("The declared public incident resource was not loaded (main: \(Bundle.main.bundleURL.path), executable: \(Bundle.main.executableURL?.path ?? "none"))")
            return
        }
        #expect(feed.incidents.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RUN_MISSING_INCIDENT_BUNDLE_TEST"] == "1"))
    func absentEntireBundleIsUnavailable() {
        #expect(PublicIncidentSnapshot.bundled == .unavailable)
    }

    @Test func invalidOrMissingDataIsUnavailableRatherThanEmptyHistory() {
        #expect(PublicIncidentSnapshot(data: nil) == .unavailable)
        #expect(PublicIncidentSnapshot(data: Data("not JSON".utf8)) == .unavailable)
        #expect(PublicIncidentSnapshot(data: Data(#"{"incidents":[{}]}"#.utf8)) == .unavailable)
        #expect(PublicIncidentSnapshot(data: Data(repeating: 32, count: PublicIncidentFeed.maximumBytes + 1)) == .unavailable)
    }

    @Test func validEmptySnapshotIsDistinctFromFailure() throws {
        let data = Data(#"{"incidents":[]}"#.utf8)
        #expect(PublicIncidentSnapshot(data: data) == .available(try PublicIncidentFeed.parse(data)))
    }
}
