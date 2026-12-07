import Fluent
import Foundation
import RegistryCore
import SQLKit
import XCTVapor
@testable import RegistryAPI

final class CandidateSupplyChainScanJobDBTests: XCTestCase {
    func testNoOutboundForPrivateCandidateOrPublicCandidateWithoutConsent() async throws {
        for visibility: PackageVisibility in [.private, .public] {
            try await ArtifactStorageClaimDBTests.withDB { app, package in
                let scanner = Scanner()
                let packageID = try package.requireID()
                package.visibility = visibility
                try await package.update(on: app.db)
                try await Self.seed(packageID, on: app.db, allowExternal: visibility == .private)
                try await JobScheduler.run(CandidateSupplyChainScanJob(scanner: scanner), on: app.db)
                let calls = await scanner.calls
                XCTAssertTrue(calls.isEmpty)
                let sql = try PublishJobs.sql(app.db)
                let licenses = try await sql.raw("""
                    SELECT identifiers, coverage_complete FROM candidate_supply_chain_reports WHERE source = 'cyclonedx'
                    """).first()
                let row = try XCTUnwrap(licenses)
                XCTAssertEqual(try row.decode(column: "identifiers", as: [String].self), ["Apache-2.0", "MIT"])
                XCTAssertTrue(try row.decode(column: "coverage_complete", as: Bool.self))
                let osv = try await sql.raw("SELECT source_available FROM candidate_supply_chain_reports WHERE source = 'osv'").first()
                XCTAssertFalse(try XCTUnwrap(osv).decode(column: "source_available", as: Bool.self))
            }
        }
    }

    func testOptedInPublicCandidateRecordsFindingsWithIndependentFreshness() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let scanner = Scanner()
            let packageID = try package.requireID()
            package.visibility = .public
            try await package.update(on: app.db)
            try await Self.seed(packageID, on: app.db, allowExternal: true)
            try await JobScheduler.run(CandidateSupplyChainScanJob(scanner: scanner), on: app.db)
            let calls = await scanner.calls
            XCTAssertEqual(calls, [["pkg:pypi/example@1.0"]])
            let sql = try PublishJobs.sql(app.db)
            let osv = try await sql.raw("""
                SELECT identifiers, queried_at, data_updated_at FROM candidate_supply_chain_reports WHERE source = 'osv'
                """).first()
            let row = try XCTUnwrap(osv)
            XCTAssertEqual(try row.decode(column: "identifiers", as: [String].self), ["OSV-FIXTURE"])
            XCTAssertNotNil(try row.decode(column: "queried_at", as: Date?.self))
            XCTAssertNil(try row.decode(column: "data_updated_at", as: Date?.self))
            let result = try await PublishSupplyChainGate.evaluate(package: packageID, version: "1.0.0", archive: Self.archive, on: sql)
            XCTAssertEqual(result?.decision, .reject)
            XCTAssertEqual(result?.gaps["osv"], .stale)
        }
    }

    private actor Scanner: CandidateAdvisoryScanning {
        private(set) var calls: [[String]] = []

        func scan(packageURLs: [String]) async throws -> CandidateAdvisorySnapshot {
            calls.append(packageURLs)
            return .init(identifiers: ["OSV-FIXTURE"], dataUpdatedAt: nil)
        }
    }

    private static let archive = String(repeating: "a", count: 64)

    private static func seed(_ package: UUID, on db: any Database, allowExternal: Bool) async throws {
        let proof = Data("trusted report fixture".utf8)
        let timestamp = Date().addingTimeInterval(-60).formatted(.iso8601)
        let bom = Data(#"""
        {"bomFormat":"CycloneDX","specVersion":"1.7","metadata":{"timestamp":"\#(timestamp)","component":{"name":"fixture","type":"application","bom-ref":"root","licenses":[{"license":{"id":"MIT"}}]}},"compositions":[{"aggregate":"complete","assemblies":["root"]}],"components":[{"name":"example","type":"library","purl":"pkg:pypi/example@1.0","licenses":[{"license":{"id":"Apache-2.0"}}]}]}
        """#.utf8)
        let sql = try PublishJobs.sql(db)
        try await sql.raw("""
            INSERT INTO package_supply_chain_policies
                (package_id, mode, max_age_seconds, reject_advisories, prohibited_licenses, allow_external_osv)
            VALUES (\(bind: package), 'enforce', 3600, true, ARRAY[]::text[], \(bind: allowExternal))
            """).run()
        try await sql.raw("""
            INSERT INTO candidate_release_evidence
                (package_id, version, archive_sha256, provenance_sha256, sbom_sha256, provenance, sbom, builder_id)
            VALUES (\(bind: package), '1.0.0', \(bind: archive), \(bind: SourceArchiveChecksum.sha256Hex(Array(proof))),
                    \(bind: SourceArchiveChecksum.sha256Hex(Array(bom))), \(bind: proof), \(bind: bom), 'builder')
            """).run()
    }
}
