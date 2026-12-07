import Crypto
import Fluent
import Foundation
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

/// Uses a public dependency fixture scanned against an official downloaded OSV database, sealed offline.
final class CandidateSupplyChainOfflineLiveTests: XCTestCase {
    func testActualOfflineOSVResultsBlockVulnerableAndPermitCleanCandidate() async throws {
        guard Environment.get("RUN_CANDIDATE_OSV_OFFLINE_LIVE_TESTS") == "1" else {
            throw XCTSkip("Requires a reviewed and signed public OSV-Scanner fixture.")
        }
        guard Environment.get("RUN_DB_INTEGRATION_TESTS") == "1",
              let database = URL(string: Environment.get("DATABASE_URL") ?? ""),
              ["localhost", "127.0.0.1"].contains(database.host ?? ""),
              database.lastPathComponent.hasPrefix("swiftregistry_test_offline_live_")
        else { throw Abort(.badRequest, reason: "Use a disposable offline live-test database.") }
        let snapshot = try XCTUnwrap(Environment.get("CANDIDATE_OSV_LIVE_SNAPSHOT"))
        let key = try XCTUnwrap(Environment.get("CANDIDATE_OSV_LIVE_PUBLIC_KEY"))
        let generation = try XCTUnwrap(Environment.get("CANDIDATE_OSV_LIVE_DATABASE_SHA256"))
        let offline = try XCTUnwrap(SignedCandidateAdvisoryScanner.configured(snapshotPath: snapshot, keyPath: key))
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let packageID = try package.requireID(), scope = try await package.$scope.get(on: app.db)
            let organization = scope.$organization.id
            let owner = User(email: "offline-validation@example.invalid", name: "Fixture")
            try await owner.create(on: app.db)
            let user = try owner.requireID()
            try await Membership(userID: user, organizationID: organization, role: .owner).create(on: app.db)
            let token = try Token(organizationID: organization, userID: user, name: "fixture",
                tokenHash: TokenHasher(pepper: "offline-validation-fixture").generate().hash, scopes: [.write])
            try await token.create(on: app.db)
            try await TokenPackageAccess(organizationID: organization, scopeID: scope.requireID(), packageID: packageID,
                tokenID: token.requireID(), permission: .publish).create(on: app.db)
            let identity = try PublishIdentity(tokenID: token.requireID(), userID: user, organizationID: organization,
                actorLabel: "offline fixture", scopes: [.packagePublish])
            let sql = try PublishJobs.sql(app.db)
            try await sql.raw("""
                INSERT INTO package_supply_chain_policies
                    (package_id, mode, max_age_seconds, reject_advisories, prohibited_licenses, allow_external_osv)
                VALUES (\(bind: packageID), 'enforce', 86400, true, ARRAY[]::text[], false)
                """).run()
            let builder = P256.Signing.PrivateKey()
            let vulnerable = try await Self.stage("1.0.0", purl: "pkg:pypi/jinja2@2.11.2", package: packageID,
                org: organization, owner: user, identity: identity, key: builder, on: app.db)
            let clean = try await Self.stage("1.0.1", purl: "pkg:pypi/itsdangerous@2.2.0", package: packageID,
                org: organization, owner: user, identity: identity, key: builder, on: app.db)

            try await JobScheduler.run(CandidateSupplyChainScanJob(scanner: nil, offline: offline), on: app.db)
            let gate = FluentPublishStore(database: app.db)
            do {
                try await gate.publish(vulnerable) {}
                XCTFail("A candidate with an affected dependency must be rejected.")
            } catch let error as PublishStoreError {
                XCTAssertEqual(error, .supplyChainPolicyRejected)
            }
            try await gate.publish(clean) {}
            let releases = try await Release.query(on: app.db).all()
            XCTAssertEqual(releases.map(\.version), ["1.0.1"])
            let attached = try await sql.raw("SELECT release_id FROM release_sboms").all()
            XCTAssertEqual(attached.count, 1)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "publish.supply_chain_policy.evaluated").all()
            XCTAssertEqual(Set(audits.map(\.outcome)), [.success, .denied])
            XCTAssertTrue(audits.allSatisfy { $0.detail?.contains(generation) == true })
        }
    }

    private static func stage(_ version: String, purl: String, package: UUID, org: UUID, owner: UUID,
                              identity: PublishIdentity, key: P256.Signing.PrivateKey, on db: any Database) async throws -> PublishInput {
        let timestamp = Date().addingTimeInterval(-30).formatted(.iso8601)
        let manifest = "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Fixture\", targets: [])\n// \(version)\n"
        let archive = ZipArchive.make(files: [("Package.swift", Array(manifest.utf8))])
        let archiveHash = SourceArchiveChecksum.sha256Hex(archive)
        let sbom = try JSONSerialization.data(withJSONObject: [
            "bomFormat": "CycloneDX", "specVersion": "1.7",
            "metadata": ["timestamp": timestamp, "component": ["name": "fixture", "type": "application", "bom-ref": "root",
                "licenses": [["license": ["id": "MIT"]]]]],
            "compositions": [["aggregate": "complete", "assemblies": ["root"]]],
            "components": [["name": "public fixture", "type": "library", "purl": purl, "licenses": [["license": ["id": "MIT"]]]]],
        ])
        let builder = "https://builder.example.invalid/osv-live"
        let source = "git+https://github.com/fixture/osv-live@refs/tags/\(version)"
        let commit = String(repeating: "a", count: 40)
        let payload = try JSONSerialization.data(withJSONObject: [
            "_type": "https://in-toto.io/Statement/v1", "predicateType": "https://slsa.dev/provenance/v1",
            "subject": [["name": "archive.zip", "digest": ["sha256": archiveHash]],
                        ["name": "sbom.cdx.json", "digest": ["sha256": SourceArchiveChecksum.sha256Hex(Array(sbom))]]],
            "predicate": ["runDetails": ["builder": ["id": builder]],
                          "buildDefinition": ["buildType": builder, "resolvedDependencies": [["uri": source, "digest": ["gitCommit": commit]]]]],
        ])
        let media = "application/vnd.in-toto+json"
        let signature = try key.signature(for: Data("DSSEv1 \(media.utf8.count) \(media) \(payload.count) ".utf8) + payload)
        let provenance = try JSONSerialization.data(withJSONObject: [
            "payloadType": media, "payload": payload.base64EncodedString(),
            "signatures": [["sig": signature.rawRepresentation.base64EncodedString()]],
        ])
        let profiles = try JSONSerialization.data(withJSONObject: [
            ["packageID": package.uuidString, "version": version, "publicKey": key.publicKey.x963Representation.base64EncodedString(),
             "builderID": builder, "buildType": builder, "sourceURI": source, "sourceCommit": commit, "externalParameters": [:]],
        ])
        let configuration = try ReleaseProvenanceConfiguration(document: profiles)
        let candidate = try await ReleaseProvenanceStore(database: db, clientIP: nil).stage(org: org, caller: owner,
            release: .init(scope: "acme", name: "tool", version: version),
            input: .init(archiveSHA256: archiveHash, provenance: provenance, sbom: sbom), configuration: configuration)
        XCTAssertTrue(candidate.created)
        let coordinates = try PublishCoordinates(scope: Scope("acme"), name: PackageName("tool"), version: SemanticVersion(version))
        return PublishInput(coordinates: coordinates, identity: identity, checksum: archiveHash, byteSize: archive.count,
            storageKey: PublishController.storageKey(coordinates, checksum: archiveHash),
            manifests: .init(defaultManifest: .init(filename: "Package.swift", content: manifest, swiftToolsVersion: nil,
                isDefault: true), versionedManifests: []))
    }
}
