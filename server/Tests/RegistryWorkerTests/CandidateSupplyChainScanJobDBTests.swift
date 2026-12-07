import Crypto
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
            let event = ObservationEvent.supplyChainPolicyAlert.rawValue
            let alerts = try await NotificationEvent.query(on: app.db).filter(\.$event == event).all()
            XCTAssertEqual(alerts.count, 1)
            let alert = try XCTUnwrap(alerts.first)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(alert.payload.utf8)) as? [String: Any])
            XCTAssertEqual(payload["decision"] as? String, "reject")
            XCTAssertFalse(alert.payload.contains("OSV-FIXTURE"))
        }
    }

    func testTrustedOfflineCoverageAllowsPrivateCandidateAndExpiresAtTheGate() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let packageID = try package.requireID()
            try await Self.seed(packageID, on: app.db, allowExternal: false)
            let key = P256.Signing.PrivateKey()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("osv-snapshot-\(UUID()).json")
            defer { try? FileManager.default.removeItem(at: file) }
            let databaseHash = String(repeating: "b", count: 64)
            let current = Date(), expiry = current.addingTimeInterval(600)
            let payload = try Self.payload(updated: current.addingTimeInterval(-300), expires: expiry, database: databaseHash,
                results: ["pkg:pypi/example@1.0": []])
            let envelope = try Self.signed(payload, key: key)
            try envelope.write(to: file, options: .atomic)
            let offline = try SignedCandidateAdvisoryScanner(file: file, publicKey: key.publicKey.x963Representation)
            let live = Scanner()
            try await JobScheduler.run(CandidateSupplyChainScanJob(scanner: live, offline: offline), on: app.db)
            let calls = await live.calls
            XCTAssertTrue(calls.isEmpty)
            let sql = try PublishJobs.sql(app.db)
            let decision = try await PublishSupplyChainGate.evaluate(package: packageID, version: "1.0.0", archive: Self.archive, on: sql)
            XCTAssertEqual(decision?.decision, .allow)
            XCTAssertEqual(decision?.databaseSHA256, databaseHash)
            try await sql.raw("UPDATE candidate_supply_chain_reports SET valid_until = clock_timestamp() - interval '1 second' WHERE source = 'osv'").run()
            let expired = try await PublishSupplyChainGate.evaluate(package: packageID, version: "1.0.0", archive: Self.archive, on: sql)
            XCTAssertEqual(expired?.decision, .hold)
            XCTAssertEqual(expired?.gaps["osv"], .unavailable)
        }
    }

    func testExpiredOfflineSnapshotQueuesOneOwnerAlertAndFreshSnapshotRestoresAllow() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let packageID = try package.requireID()
            let organization = try await package.$scope.get(on: app.db).$organization.id
            try await Self.seed(packageID, on: app.db, allowExternal: false)
            let event = ObservationEvent.supplyChainPolicyAlert.rawValue
            let owner = User(email: "scanner-owner@example.invalid", name: "Owner")
            let member = User(email: "scanner-member@example.invalid", name: "Member")
            for (user, role) in [(owner, MembershipRole.owner), (member, .member)] {
                try await user.create(on: app.db)
                let userID = try user.requireID()
                try await Membership(userID: userID, organizationID: organization, role: role).create(on: app.db)
                let preference = NotificationPreference()
                preference.$organization.id = organization
                preference.$user.id = userID
                preference.event = event
                preference.email = true
                try await preference.create(on: app.db)
            }

            let now = Date()
            let key = P256.Signing.PrivateKey()
            let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent("osv-snapshot-\(UUID()).json")
            defer { try? FileManager.default.removeItem(at: snapshot) }
            let expired = try Self.payload(updated: now.addingTimeInterval(-600), expires: now.addingTimeInterval(-60),
                database: String(repeating: "a", count: 64), results: ["pkg:pypi/example@1.0": []])
            try Self.signed(expired, key: key).write(to: snapshot, options: .atomic)
            let offline = try SignedCandidateAdvisoryScanner(file: snapshot, publicKey: key.publicKey.x963Representation)
            let live = Scanner()
            let job = CandidateSupplyChainScanJob(scanner: live, offline: offline)
            let sql = try PublishJobs.sql(app.db)
            func makeReportDue() async throws {
                try await sql.raw("""
                    UPDATE candidate_supply_chain_reports SET queried_at = clock_timestamp() - interval '6 minutes'
                    WHERE package_id = \(bind: packageID) AND source = 'osv'
                    """).run()
            }

            let first = try await JobScheduler.run(job, on: app.db, at: now)
            XCTAssertTrue(first)
            let held = try await PublishSupplyChainGate.evaluate(package: packageID, version: "1.0.0", archive: Self.archive, on: sql)
            XCTAssertEqual(held?.decision, .hold)
            XCTAssertEqual(held?.gaps["osv"], .unavailable)
            try await makeReportDue()
            let duplicate = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(job.interval))
            XCTAssertTrue(duplicate)

            let alerts = try await NotificationEvent.query(on: app.db).filter(\.$event == event).all()
            XCTAssertEqual(alerts.count, 1)
            let alert = try XCTUnwrap(alerts.first)
            XCTAssertEqual(alert.$organization.id, organization)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(alert.payload.utf8)) as? [String: Any])
            XCTAssertEqual(payload["decision"] as? String, "hold")
            XCTAssertEqual((payload["gaps"] as? [String: String])?["osv"], "unavailable")
            let deliveries = try await NotificationEmailDelivery.query(on: app.db).filter(\.$event.$id == alert.requireID()).all()
            XCTAssertEqual(deliveries.map(\.$user.id), [try owner.requireID()])
            XCTAssertEqual(deliveries.map(\.status), ["pending"])

            let hash = String(repeating: "b", count: 64)
            let fresh = try Self.payload(updated: now.addingTimeInterval(-30), expires: now.addingTimeInterval(600),
                database: hash, results: ["pkg:pypi/example@1.0": []])
            try Self.signed(fresh, key: key).write(to: snapshot, options: .atomic)
            try await makeReportDue()
            let refresh = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(2 * job.interval))
            XCTAssertTrue(refresh)
            let recovered = try await PublishSupplyChainGate.evaluate(package: packageID, version: "1.0.0", archive: Self.archive, on: sql)
            XCTAssertEqual(recovered?.decision, .allow)
            XCTAssertEqual(recovered?.databaseSHA256, hash)
            let calls = await live.calls
            XCTAssertTrue(calls.isEmpty)
            let finalAlerts = try await NotificationEvent.query(on: app.db).filter(\.$event == event).all()
            XCTAssertEqual(finalAlerts.map(\.id), [alert.id])
        }
    }

    func testSignedSnapshotDistinguishesUncoveredVersionsAndRejectsTamperingAndExpiry() async throws {
        let key = P256.Signing.PrivateKey()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("osv-snapshot-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let current = Date(timeIntervalSince1970: 1_800_000_000)
        let databaseHash = String(repeating: "c", count: 64)
        let updated = current.addingTimeInterval(-300), expiry = current.addingTimeInterval(10)
        let payload = try Self.payload(updated: updated, expires: expiry, database: databaseHash,
            results: ["pkg:pypi/example@1.0": ["OSV-1"], "pkg:pypi/example@2.0": []])
        try Self.signed(payload, key: key).write(to: file, options: .atomic)
        var scanner = try SignedCandidateAdvisoryScanner(file: file, publicKey: key.publicKey.x963Representation)
        scanner.now = { current }
        let incomplete = try await scanner.scan(packageURLs: ["pkg:pypi/example@1.0", "pkg:pypi/example@3.0"])
        XCTAssertFalse(incomplete.coverageComplete)
        XCTAssertEqual(incomplete.identifiers, ["OSV-1"])
        XCTAssertEqual(incomplete.databaseSHA256, databaseHash)
        let complete = try await scanner.scan(packageURLs: ["pkg:pypi/example@2.0"])
        XCTAssertTrue(complete.coverageComplete)
        XCTAssertTrue(complete.identifiers.isEmpty)
        XCTAssertEqual(complete.validUntil, expiry)

        for (bytes, clock) in [
            (try Self.signed(payload, key: P256.Signing.PrivateKey()), current),
            (try Self.signed(payload, key: key), expiry),
        ] {
            try bytes.write(to: file, options: .atomic)
            scanner.now = { clock }
            do {
                _ = try await scanner.scan(packageURLs: ["pkg:pypi/example@1.0"])
                XCTFail("Invalid offline snapshot must be rejected")
            } catch SignedCandidateAdvisoryScanner.Failure.invalidSnapshot {}
        }
    }

    private static func payload(updated: Date, expires: Date, database: String, results: [String: [String]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "version": 1, "dataUpdatedAt": updated.formatted(.iso8601), "expiresAt": expires.formatted(.iso8601),
            "databaseSHA256": database, "results": results,
        ])
    }

    private static func signed(_ payload: Data, key: P256.Signing.PrivateKey) throws -> Data {
        let signature = try key.signature(for: SignedCandidateAdvisoryScanner.signingPrefix + payload)
        return try JSONSerialization.data(withJSONObject: [
            "payload": payload.base64EncodedString(), "signature": signature.derRepresentation.base64EncodedString(),
        ])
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
