import Fluent
import Foundation
@testable import RegistryCore
import RegistryTestSupport
import SQLKit
import XCTVapor
@testable import RegistryAPI

final class PublishSupplyChainGateDBTests: XCTestCase {
    func testEnforceHoldsThenRejectsAndFreshCleanEvidenceCommitsWithRelease() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let identity = try await Self.publisher(app, package: package)
            let packageID = try package.requireID(), sql = try PublishJobs.sql(app.db)
            try await Self.configure(.enforce, package: packageID, sql: sql)
            let input = try Self.publication(identity)
            let store = FluentPublishStore(database: app.db)
            for failure: PublishStoreError in [.supplyChainEvidencePending, .supplyChainPolicyRejected] {
                if failure == .supplyChainPolicyRejected {
                    try await Self.seedEvidence(package: packageID, archive: input.checksum, sql: sql)
                }
                do {
                    try await store.publish(input) {}
                    XCTFail("Expected policy denial")
                } catch let error as PublishStoreError {
                    XCTAssertEqual(error, failure)
                }
                let count = try await Release.query(on: app.db).count()
                XCTAssertEqual(count, 0)
                let claims = try await sql.raw("SELECT storage_key FROM artifact_storage_claims").all()
                XCTAssertTrue(claims.isEmpty)
            }
            let denied = try await AuditEvent.query(on: app.db).filter(\.$action == "publish.supply_chain_policy.evaluated").all()
            XCTAssertEqual(denied.map(\.outcome), [.denied, .denied])
            try await sql.raw("UPDATE candidate_supply_chain_reports SET identifiers = '{}' WHERE source = 'osv'").run()
            try await store.publish(input) {}
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 1)
            let evidence = try await sql.raw("""
                SELECT p.document AS provenance, b.document AS sbom FROM release_provenance p
                JOIN release_sboms b ON b.release_id = p.release_id AND b.provenance_sha256 = p.document_sha256
                """).first()
            let documents = try XCTUnwrap(evidence)
            XCTAssertEqual(try documents.decode(column: "provenance", as: Data.self), Self.proof)
            XCTAssertEqual(try documents.decode(column: "sbom", as: Data.self), Self.sbom)
            let inventory = try await Self.inventory(app, identity: identity)
            XCTAssertEqual(inventory.policyEvaluation?.decision, .allow)
            XCTAssertEqual(inventory.entries.count, 1)
            let reader = try ReadAuthorization(principal: .user(userID: XCTUnwrap(identity.userID),
                organizationID: XCTUnwrap(identity.organizationID)))
            let evidenceSummary = try await FluentPackageQuery(database: app.db).releaseEvidence(scope: "acme", name: "tool",
                version: "1.0.0", authorization: reader)
            XCTAssertEqual(evidenceSummary?.publishAuthorization, .registryToken)
            XCTAssertEqual(evidenceSummary?.provenanceVerified, true)
            XCTAssertEqual(evidenceSummary?.sbomLinked, true)
            XCTAssertEqual(evidenceSummary?.policyEvaluation?.decision, .allow)
            XCTAssertEqual(evidenceSummary?.policyEvaluation?.osvCoverage, .complete)
            do {
                _ = try await FluentPackageQuery(database: app.db).releaseEvidence(scope: "acme", name: "tool",
                    version: "1.0.0", authorization: .anonymous)
                XCTFail("Private package evidence cannot be read anonymously")
            } catch let error as RegistryReadError {
                XCTAssertEqual(error, .packageNotFound)
            }
        }
    }

    func testQueuedPublicationUsesSamePolicyAndWarnAllowsRelease() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let identity = try await Self.publisher(app, package: package)
            let packageID = try package.requireID(), sql = try PublishJobs.sql(app.db)
            try await Self.configure(.enforce, package: packageID, sql: sql)
            let (first, firstStorage) = try await Self.queue(app, identity: identity)
            let blockedWorker = AsyncPublishJob(database: app.db, store: firstStorage)
            try await app.db.transaction { db in try await blockedWorker.run(db) }
            try await blockedWorker.afterRun()
            let blocked = try await PublishJob.find(first.requireID(), on: app.db)
            XCTAssertEqual(blocked?.state, "failed")
            XCTAssertNil(blocked?.stagingKey)
            let problem = try XCTUnwrap(blocked?.problemJSON)
            XCTAssertEqual(try JSONDecoder().decode(RegistryProblem.self, from: Data(problem.utf8)).status, 409)
            let blockedReleases = try await Release.query(on: app.db).count()
            XCTAssertEqual(blockedReleases, 0)

            try await Self.configure(.warn, package: packageID, sql: sql)
            let (second, secondStorage) = try await Self.queue(app, identity: identity)
            let worker = AsyncPublishJob(database: app.db, store: secondStorage)
            try await app.db.transaction { db in try await worker.run(db) }
            try await worker.afterRun()
            let published = try await PublishJob.find(second.requireID(), on: app.db)
            XCTAssertEqual(published?.state, "succeeded")
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 1)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "publish.supply_chain_policy.evaluated").all()
            XCTAssertEqual(Set(audits.map(\.outcome)), [.denied, .warning])
            try await Self.configure(.enforce, package: packageID, sql: sql)
            let inventory = try await Self.inventory(app, identity: identity)
            XCTAssertEqual(inventory.policyEvaluation?.decision, .warn)
            XCTAssertEqual(inventory.policyEvaluation?.osvCoverage, .missing)
            XCTAssertNotNil(inventory.policyEvaluation?.evaluatedAt)
            XCTAssertTrue(inventory.entries.isEmpty)
            let event = ObservationEvent.supplyChainPolicyAlert.rawValue
            let alerts = try await NotificationEvent.query(on: app.db).filter(\.$event == event).all()
            let payloads = try alerts.map { alert in
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data(alert.payload.utf8)) as? [String: Any])
            }
            XCTAssertEqual(Set(payloads.compactMap { $0["decision"] as? String }), ["hold", "warn"])
            for payload in payloads {
                XCTAssertEqual(Set(payload.keys), ["event", "decision", "gaps", "findingCounts"])
            }
        }
    }

    private static func inventory(_ app: Application, identity: PublishIdentity) async throws -> ReleaseProvenanceStore.Inventory {
        try await ReleaseProvenanceStore(database: app.db, clientIP: nil).inventory(
            org: XCTUnwrap(identity.organizationID), caller: XCTUnwrap(identity.userID),
            release: .init(scope: "acme", name: "tool", version: "1.0.0"))
    }

    private static let proof = Data(#"{"fixture":"verified DSSE snapshot"}"#.utf8)
    private static let sbom = Data(#"{"fixture":"verified SBOM snapshot"}"#.utf8)

    private static func configure(_ mode: ReleaseSupplyChainPolicy.Mode, package: UUID, sql: any SQLDatabase) async throws {
        try await sql.raw("""
            INSERT INTO package_supply_chain_policies (package_id, mode, max_age_seconds, reject_advisories, prohibited_licenses)
            VALUES (\(bind: package), \(bind: mode.rawValue), 3600, true, ARRAY['GPL-3.0-only'])
            ON CONFLICT (package_id) DO UPDATE SET mode = EXCLUDED.mode
            """).run()
    }

    private static func seedEvidence(package: UUID, archive: String, sql: any SQLDatabase) async throws {
        let provenance = SourceArchiveChecksum.sha256Hex(Array(proof))
        let inventory = SourceArchiveChecksum.sha256Hex(Array(sbom))
        try await sql.raw("""
            INSERT INTO candidate_release_evidence
                (package_id, version, archive_sha256, provenance_sha256, sbom_sha256, provenance, sbom, builder_id)
            VALUES (\(bind: package), '1.0.0', \(bind: archive), \(bind: provenance), \(bind: inventory), \(bind: proof), \(bind: sbom), 'builder')
            """).run()
        try await sql.raw("""
            INSERT INTO candidate_supply_chain_reports
                (package_id, version, archive_sha256, provenance_sha256, source, queried_at, data_updated_at,
                 source_available, coverage_complete, identifiers, database_sha256, valid_until)
            VALUES
                (\(bind: package), '1.0.0', \(bind: archive), \(bind: provenance), 'osv', now(), now(), true, true, ARRAY['OSV-POLICY-FIXTURE'], repeat('a',64), now() + interval '10 minutes'),
                (\(bind: package), '1.0.0', \(bind: archive), \(bind: provenance), 'cyclonedx', now(), now(), true, true, ARRAY['MIT'], NULL, NULL)
            """).run()
    }

    private static func publisher(_ app: Application, package: RegistryCore.Package) async throws -> PublishIdentity {
        let scope = try await package.$scope.get(on: app.db), org = scope.$organization.id
        let owner = User(email: "publish-policy@example.invalid", name: "Publisher")
        try await owner.create(on: app.db)
        let id = try owner.requireID()
        try await Membership(userID: id, organizationID: org, role: .owner).create(on: app.db)
        let token = try Token(organizationID: org, userID: id, name: "fixture",
            tokenHash: TokenHasher(pepper: "candidate-publish-gate-fixture").generate().hash, scopes: [.write])
        try await token.create(on: app.db)
        try await TokenPackageAccess(organizationID: org, scopeID: scope.requireID(), packageID: package.requireID(),
            tokenID: token.requireID(), permission: .publish).create(on: app.db)
        return try .init(tokenID: token.requireID(), userID: id, organizationID: org, actorLabel: owner.email, scopes: [.packagePublish])
    }

    private static let manifest = "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Fixture\", targets: [])\n"

    private static func publication(_ identity: PublishIdentity) throws -> PublishInput {
        let coordinates = try PublishCoordinates(scope: Scope("acme"), name: PackageName("tool"), version: SemanticVersion("1.0.0"))
        let bytes = ZipArchive.make(files: [("Package.swift", Array(manifest.utf8))])
        let checksum = SourceArchiveChecksum.sha256Hex(bytes)
        return .init(coordinates: coordinates, identity: identity, checksum: checksum, byteSize: bytes.count,
            storageKey: PublishController.storageKey(coordinates, checksum: checksum),
            manifests: .init(defaultManifest: .init(filename: "Package.swift", content: manifest, swiftToolsVersion: nil,
                isDefault: true), versionedManifests: []))
    }

    private actor GateArtifactStore: ArtifactStore {
        private var objects: [String: [UInt8]]

        init(objects: [String: [UInt8]]) { self.objects = objects }

        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {
            objects[storageKey] = bytes
        }

        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
            guard range == nil, let bytes = objects[storageKey] else { throw ArtifactStoreError.objectNotFound }
            return ArtifactObject(stream: ArtifactByteStream(buffers: [ByteBuffer(bytes: bytes)]), byteCount: Int64(bytes.count))
        }

        func deleteStaging(storageKey: String) async throws {
            objects.removeValue(forKey: storageKey)
        }
    }

    private static func queue(_ app: Application, identity: PublishIdentity) async throws -> (PublishJob, GateArtifactStore) {
        let bytes = ZipArchive.make(files: [("Package.swift", Array(manifest.utf8))])
        let org = try XCTUnwrap(identity.organizationID)
        let time = Date(), id = UUID()
        let input = try QueuedPublishInput(identity: identity, metadata: nil, visibility: .private,
            signature: nil, archive: bytes, clientIP: nil)
        let job = PublishJob()
        job.id = id; job.organizationID = org; job.actorID = identity.userID
        job.scope = "acme"; job.name = "tool"; job.version = "1.0.0"; job.state = "queued"
        job.inputJSON = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
        job.releaseURL = "https://registry.test/acme/tool/1.0.0"
        let key = "publish-staging/\(id.uuidString.lowercased()).zip"
        job.stagingKey = key; job.ready = true; job.attempts = 0
        job.availableAt = time; job.createdAt = time; job.updatedAt = time; job.expiresAt = time.addingTimeInterval(900)
        try await job.create(on: app.db)
        return (job, GateArtifactStore(objects: [key: bytes]))
    }
}
