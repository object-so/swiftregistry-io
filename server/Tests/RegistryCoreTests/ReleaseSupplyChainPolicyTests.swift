import Foundation
@testable import RegistryCore
import XCTest

final class ReleaseSupplyChainPolicyTests: XCTestCase {
    typealias Policy = ReleaseSupplyChainPolicy

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let target = Policy.Target(packageID: UUID(), version: "1.0.0", archiveSHA256: String(repeating: "a", count: 64),
                                       sbomSHA256: String(repeating: "b", count: 64))

    func testHistoricalPolicyCoverageIsOptionalAndBoundToTheArchive() throws {
        let archive = target.archiveSHA256
        let legacy = #"{"decision":"warn","evaluatedAt":100,"archiveSHA256":"\#(archive)"}"#
        let recorded = try XCTUnwrap(ReleasePolicyEvaluation.recorded(in: legacy, archiveSHA256: archive))
        XCTAssertEqual(recorded.decision, .warn)
        XCTAssertNil(recorded.osvCoverage)
        XCTAssertNil(ReleasePolicyEvaluation.recorded(in: legacy, archiveSHA256: String(repeating: "b", count: 64)))

        let current = #"{"decision":"warn","evaluatedAt":100,"archiveSHA256":"\#(archive)","gaps":{"osv":"stale"},"dataUpdatedAt":{"osv":40}}"#
        let evaluated = try XCTUnwrap(ReleasePolicyEvaluation.recorded(in: current, archiveSHA256: archive))
        XCTAssertEqual(evaluated.osvCoverage, .stale)
    }

    func testPolicyDistinguishesAdvisoriesAndLicenseViolationsAcrossModes() throws {
        let reports = [Policy.Source.osv: report(.osv, ["OSV-1"]), .cyclonedx: report(.cyclonedx, ["MIT", "GPL-3.0-only"])]
        for (mode, decision): (Policy.Mode, Policy.Decision) in [(.monitor, .observe), (.warn, .warn), (.enforce, .reject)] {
            let result = evaluate(try policy(mode), reports)
            XCTAssertEqual(result.decision, decision)
            XCTAssertEqual(result.findings, [.osv: ["OSV-1"], .cyclonedx: ["GPL-3.0-only"]])
            XCTAssertTrue(result.gaps.isEmpty)
        }
        let absent = evaluate(nil, reports)
        XCTAssertEqual(absent.decision, .notConfigured)
        let clean = evaluate(try policy(), [.osv: report(.osv, []), .cyclonedx: report(.cyclonedx, ["MIT"])])
        XCTAssertEqual(clean.decision, .allow)
    }

    func testMissingStaleIncompleteOrUnavailableEvidenceCannotPassEnforcement() throws {
        let enforce = try policy()
        let goodLicense = report(.cyclonedx, ["MIT"])
        let cases: [(Policy.Report?, Policy.EvidenceGap)] = [
            (nil, .missing),
            (report(.osv, [], updated: now.addingTimeInterval(-3600)), .stale),
            (report(.osv, [], updated: now.addingTimeInterval(1)), .stale),
            (report(.osv, [], includeUpdate: false), .stale),
            (report(.osv, [], complete: false), .incomplete),
            (report(.osv, [], available: false), .unavailable),
            (report(.cyclonedx, []), .mismatched),
            (report(.osv, [], target: differentTarget), .mismatched),
        ]
        for (scan, gap) in cases {
            var reports: [Policy.Source: Policy.Report] = [.cyclonedx: goodLicense]
            reports[.osv] = scan
            let result = evaluate(enforce, reports)
            XCTAssertEqual(result.decision, .hold)
            XCTAssertEqual(result.gaps, [.osv: gap])
        }
    }

    func testExceptionNeedsExactEvidenceAndSourceAndMustBeActive() throws {
        let rule = try policy()
        let reports = [Policy.Source.osv: report(.osv, ["OSV-1"]), .cyclonedx: report(.cyclonedx, ["MIT"])]
        let approved = exception(.osv, "OSV-1", expiresAt: now.addingTimeInterval(1))
        XCTAssertEqual(evaluate(rule, reports, [approved]).decision, .allow)
        XCTAssertEqual(evaluate(rule, reports, [approved]).acceptedExceptions, [approved])
        for invalid in [
            exception(.osv, "OSV-1", expiresAt: now),
            exception(.osv, "OSV-1", expiresAt: now.addingTimeInterval(1), target: differentTarget),
            exception(.cyclonedx, "OSV-1", expiresAt: now.addingTimeInterval(1)),
            exception(.osv, "OSV-2", expiresAt: now.addingTimeInterval(1)),
            exception(.osv, "OSV-1", expiresAt: now.addingTimeInterval(2), approvedAt: now.addingTimeInterval(1)),
            exception(.osv, "OSV-1", expiresAt: now.addingTimeInterval(1), reason: "  "),
        ] {
            let result = evaluate(rule, reports, [invalid])
            XCTAssertEqual(result.decision, .reject)
            XCTAssertTrue(result.acceptedExceptions.isEmpty)
        }
        let partial = [Policy.Source.osv: report(.osv, ["OSV-1"], complete: false), .cyclonedx: report(.cyclonedx, ["MIT"])]
        XCTAssertEqual(evaluate(rule, partial, [approved]).decision, .hold)
    }

    private var differentTarget: Policy.Target {
        .init(packageID: target.packageID, version: target.version, archiveSHA256: target.archiveSHA256,
              sbomSHA256: String(repeating: "c", count: 64))
    }

    private func policy(_ mode: Policy.Mode = .enforce) throws -> Policy {
        try Policy(mode: mode, maxAge: 3600, rejectAdvisories: true, prohibitedLicenses: ["GPL-3.0-only"])
    }

    private func report(_ source: Policy.Source, _ identifiers: Set<String>, updated: Date? = nil,
                        includeUpdate: Bool = true, available: Bool = true, complete: Bool = true,
                        target: Policy.Target? = nil) -> Policy.Report {
        .init(target: target ?? self.target, source: source, queriedAt: now,
              dataUpdatedAt: includeUpdate ? (updated ?? now.addingTimeInterval(-10)) : nil,
              sourceAvailable: available, coverageComplete: complete, identifiers: identifiers)
    }

    private func exception(_ source: Policy.Source, _ identifier: String, expiresAt: Date, target: Policy.Target? = nil,
                           approvedAt: Date? = nil, reason: String = "Review approved") -> Policy.Exception {
        .init(target: target ?? self.target, source: source, identifier: identifier, reason: reason, approvedBy: UUID(),
              approvedAt: approvedAt ?? now.addingTimeInterval(-10), expiresAt: expiresAt)
    }

    private func evaluate(_ policy: Policy?, _ reports: [Policy.Source: Policy.Report],
                          _ exceptions: [Policy.Exception] = []) -> Policy.Evaluation {
        Policy.evaluate(policy, target: target, reports: reports, exceptions: exceptions, now: now)
    }
}
