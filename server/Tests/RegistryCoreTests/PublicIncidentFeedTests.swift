import Foundation
import Testing
@testable import RegistryCore

@Suite struct PublicIncidentFeedTests {
    private func text(_ value: String = "Synthetic fixture") -> [String: String] {
        ["ko": value, "en": value, "ja": value]
    }

    private func incident(_ id: String = "fixture-incident") -> [String: Any] {
        ["id": id, "title": text(), "severity": "degraded", "affected": ["package-downloads"],
         "startedAt": "2026-10-16T01:00:00Z", "resolvedAt": "2026-10-16T02:00:00Z",
         "updates": [
             ["at": "2026-10-16T01:00:00Z", "status": "identified", "text": text()],
             ["at": "2026-10-16T02:00:00Z", "status": "resolved", "text": text()],
         ]]
    }

    private func parse(_ records: [[String: Any]]) throws -> PublicIncidentFeed {
        try PublicIncidentFeed.parse(JSONSerialization.data(withJSONObject: ["incidents": records]))
    }

    @Test func emptyFeedDoesNotInventAnIncident() throws {
        #expect(try parse([]).incidents.isEmpty)
    }

    @Test func validatedRecordsRoundTripWithOnlyPublicFields() throws {
        var record = incident()
        record["privatePublicationRecord"] = "synthetic-private-record"
        let feed = try parse([record])
        #expect(feed.incidents.count == 1)
        #expect(feed.incidents[0].id == "fixture-incident")
        #expect(feed.incidents[0].severity == .degraded)
        #expect(feed.incidents[0].updates.last?.status == .resolved)
        let encoded = try JSONEncoder().encode(feed)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("synthetic-private-record"))
        #expect(try PublicIncidentFeed.parse(encoded) == feed)
    }

    @Test(arguments: ["", ".", "..", "../x", "a/b", "a\\b", "%2f", "Uppercase", "-start", "x\n", String(repeating: "x", count: 65)])
    func rejectsUnsafeIDs(_ id: String) throws {
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([incident(id)]) }
    }

    @Test func duplicateIDsAndComponentsAreRejected() throws {
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([incident(), incident()]) }
        var record = incident()
        record["affected"] = ["cdn", "cdn"]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record["affected"] = [String]()
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
    }

    @Test func unknownEnumsAndMissingLocalesAreRejected() throws {
        var record = incident()
        record["severity"] = "healthy"
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["affected"] = ["unknown-component"]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["title"] = ["en": "Missing locales"]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["title"] = text("   \n")
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["updates"] = [["at": "2026-10-16T02:00:00Z", "status": "unknown", "text": text()]]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
    }

    @Test(arguments: ["2026-02-31T01:00:00Z", "2026-10-16", "2026-10-16T01:00:00", "2026-10-16T24:00:00Z", "2026-10-16T01:00:00Z\n"])
    func rejectsMalformedInstants(_ raw: String) throws {
        var record = incident(); record["startedAt"] = raw
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
    }

    @Test func equivalentOffsetAndFractionalInstantsAreAccepted() throws {
        var record = incident()
        record["startedAt"] = "2026-10-16T10:00:00+09:00"
        record["resolvedAt"] = "2026-10-16T02:00:00.000Z"
        #expect(try parse([record]).incidents.count == 1)
    }

    @Test func submillisecondOrderingMustNotBeRoundedAway() throws {
        var record = incident()
        record["resolvedAt"] = "2026-10-16T01:00:00.000000001Z"
        record["updates"] = [
            ["at": "2026-10-16T01:00:00.000000002Z", "status": "identified", "text": text()],
            ["at": "2026-10-16T01:00:00.000000001Z", "status": "resolved", "text": text()],
        ]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
    }

    @Test func nanosecondInstantsAndLowercaseRFCMarkersAreAccepted() throws {
        var record = incident()
        record["startedAt"] = "2026-10-16t01:00:00z"
        record["resolvedAt"] = "2026-10-16T02:00:00.000000002Z"
        record["updates"] = [
            ["at": "2026-10-16T02:00:00.000000001Z", "status": "monitoring", "text": text()],
            ["at": "2026-10-16T02:00:00.000000002Z", "status": "resolved", "text": text()],
        ]
        #expect(try parse([record]).incidents.count == 1)
    }

    @Test func inconsistentChronologyIsRejected() throws {
        var record = incident()
        record["resolvedAt"] = "2026-10-16T00:00:00Z"
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident()
        record["updates"] = [["at": "2026-10-16T00:59:59Z", "status": "identified", "text": text()]]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record["updates"] = [["at": "2026-10-16T02:00:01Z", "status": "resolved", "text": text()]]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record["updates"] = [
            ["at": "2026-10-16T02:00:00Z", "status": "monitoring", "text": text()],
            ["at": "2026-10-16T01:00:00Z", "status": "resolved", "text": text()],
        ]
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
    }

    @Test func lastEventAndResolutionMustAgree() throws {
        var record = incident(); record.removeValue(forKey: "resolvedAt")
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record["updates"] = [["at": "2026-10-16T01:00:00Z", "status": "investigating", "text": text()]]
        #expect(try parse([record]).incidents[0].resolvedAt == nil)
        record["resolvedAt"] = "2026-10-16T02:00:00Z"
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
    }

    @Test func boundsAndOptionalTextAreChecked() throws {
        #expect(throws: PublicIncidentFeedError.tooLarge) {
            try PublicIncidentFeed.parse(Data(repeating: 32, count: PublicIncidentFeed.maximumBytes + 1))
        }
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse((0...256).map { incident("fixture-\($0)") }) }
        var record = incident(); record["title"] = text(String(repeating: "x", count: 257))
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["updates"] = [[String: Any]]()
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["updates"] = (0...256).map { _ in
            ["at": "2026-10-16T02:00:00Z", "status": "resolved", "text": text()] as [String: Any]
        }
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["rootCause"] = text("")
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
        record = incident(); record["prevention"] = text(String(repeating: "x", count: 4097))
        #expect(throws: PublicIncidentFeedError.invalidFeed) { try parse([record]) }
    }
}
