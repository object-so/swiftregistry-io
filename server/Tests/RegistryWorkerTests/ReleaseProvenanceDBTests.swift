import Crypto
import Fluent
import Foundation
import PostgresNIO
import RegistryCore
import SQLKit
import XCTVapor
@testable import RegistryAPI

final class ReleaseProvenanceDBTests: XCTestCase {
    func testVerifiedBytesAreImmutableAndScopedToAuthorizedPackageReaders() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let scope = try await package.$scope.get(on: app.db)
            let orgID = scope.$organization.id
            let packageID = try package.requireID()
            let owner = User(email: "provenance-owner@example.invalid", name: "Owner")
            let member = User(email: "provenance-member@example.invalid", name: "Member")
            try await owner.create(on: app.db)
            try await member.create(on: app.db)
            let ownerID = try owner.requireID()
            try await Membership(userID: ownerID, organizationID: orgID, role: .owner).create(on: app.db)
            let membership = try Membership(userID: member.requireID(), organizationID: orgID, role: .member)
            try await membership.create(on: app.db)
            let archive = SourceArchiveChecksum.sha256Hex([1, 2, 3])

            let signer = P256.Signing.PrivateKey()
            let configuration = try Self.configuration(package: packageID, key: signer)
            try configureReleaseProvenance(app, trustFile: "")
            XCTAssertNil(app.releaseProvenance)
            app.releaseProvenance = try ReleaseProvenanceConfiguration(document: configuration)
            let hasher = try TokenHasher(pepper: "release-provenance-db-fixture")
            let ownerToken = hasher.generate(), memberToken = hasher.generate()
            let expires = Date().addingTimeInterval(600)
            try await Session(userID: ownerID, tokenHash: ownerToken.hash, expiresAt: expires).create(on: app.db)
            try await Session(userID: member.requireID(), tokenHash: memberToken.hash, expiresAt: expires).create(on: app.db)
            app.tokenHasher = hasher
            app.sessionStoreFactory = { req in FluentSessionStore(database: req.db) }
            configureSigningStore(app)
            try app.register(collection: SigningController())

            let inventory = Data(#"{"bomFormat":"CycloneDX","specVersion":"1.7","components":[{"type":"library","name":"fixture"}]}"#.utf8)
            let sbomDigest = SourceArchiveChecksum.sha256Hex(Array(inventory))
            let bytes = try Self.envelope(checksum: archive, signer: signer, sbomDigest: sbomDigest)
            let digest = SourceArchiveChecksum.sha256Hex(Array(bytes))
            let path = "api/orgs/\(orgID)/packages/acme/tool/releases/1.0.0/provenance"
            let readPath = "\(path)/\(digest)"
            let add: @Sendable (String, Data?, inout XCTHTTPRequest) -> Void = { token, document, request in
                let csrf = DashboardCSRF.token(hasher: hasher, session: token)
                var cookies = HTTPCookies()
                cookies[SessionCookie.name] = .init(string: token)
                cookies[DashboardCSRF.cookieName(production: false)] = .init(string: csrf)
                request.headers.cookie = cookies
                request.headers.replaceOrAdd(name: DashboardCSRF.header, value: csrf)
                if let document {
                    request.headers.contentType = .json
                    request.body = ByteBuffer(bytes: document)
                }
            }
            let policyPath = "api/orgs/\(orgID)/packages/acme/tool/supply-chain-policy"
            let rawPolicy = Data(#"{"mode":"enforce","maxAgeSeconds":3600,"rejectAdvisories":true,"prohibitedLicenses":["MIT","GPL-3.0-only"]}"#.utf8)
            let invalidPolicy = Data(#"{"mode":"warn","maxAgeSeconds":3600,"rejectAdvisories":true,"prohibitedLicenses":["UNKNOWN-LICENSE"]}"#.utf8)
            try await app.test(.GET, policyPath, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async throws in
                XCTAssertEqual(result.status, .ok)
                let body = try JSONSerialization.jsonObject(with: Data(result.body.readableBytesView)) as? [String: Any]
                XCTAssertTrue(body?["policy"] is NSNull)
            }
            try await app.test(.PUT, policyPath, beforeRequest: { add(memberToken.plaintext, rawPolicy, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.PUT, policyPath, beforeRequest: {
                add(ownerToken.plaintext, rawPolicy, &$0)
                $0.headers.remove(name: DashboardCSRF.header)
            }) { result async in
                XCTAssertEqual(result.status, .forbidden)
            }
            try await app.test(.PUT, policyPath, beforeRequest: { add(ownerToken.plaintext, invalidPolicy, &$0) }) { result async in
                XCTAssertEqual(result.status, .unprocessableEntity)
            }
            for _ in 0..<2 {
                try await app.test(.PUT, policyPath, beforeRequest: { add(ownerToken.plaintext, rawPolicy, &$0) }) { result async throws in
                    XCTAssertEqual(result.status, .ok)
                    let policy = try result.content.decode(PackageSupplyChainPolicyStore.Response.self).policy
                    XCTAssertEqual(policy?.mode, .enforce)
                    XCTAssertEqual(policy?.maxAgeSeconds, 3600)
                    XCTAssertEqual(policy?.prohibitedLicenses, ["GPL-3.0-only", "MIT"])
                }
            }
            try await app.test(.GET, policyPath, beforeRequest: { add(memberToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.GET, policyPath, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async throws in
                XCTAssertEqual(result.headers.first(name: .cacheControl), "private, no-store")
                XCTAssertEqual(try result.content.decode(PackageSupplyChainPolicyStore.Response.self).policy?.mode, .enforce)
            }
            let policyAudit = try await AuditEvent.query(on: app.db).filter(\.$action == "supply_chain.policy.updated").all()
            XCTAssertEqual(policyAudit.count, 1)
            XCTAssertEqual(policyAudit.first?.$actor.id, ownerID)
            let update = try XCTUnwrap(policyAudit.first?.detail)
            XCTAssertTrue(update.contains("GPL-3.0-only"))
            for _ in 0..<2 {
                try await app.test(.DELETE, policyPath, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async in
                    XCTAssertEqual(result.status, .noContent)
                }
            }
            let removals = try await AuditEvent.query(on: app.db).filter(\.$action == "supply_chain.policy.deleted").count()
            XCTAssertEqual(removals, 1)
            let staging = "api/orgs/\(orgID)/packages/acme/tool/release-candidates/1.0.0/evidence"
            let candidate = try JSONEncoder().encode(ReleaseProvenanceStore.CandidateEvidenceInput(
                archiveSHA256: archive, provenance: bytes, sbom: inventory))
            let mismatched = try JSONEncoder().encode(ReleaseProvenanceStore.CandidateEvidenceInput(
                archiveSHA256: archive, provenance: bytes, sbom: inventory + Data(" ".utf8)))
            try await app.test(.POST, staging, beforeRequest: { add(memberToken.plaintext, candidate, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.POST, staging, beforeRequest: { add(ownerToken.plaintext, mismatched, &$0) }) { result async in
                XCTAssertEqual(result.status, .unprocessableEntity)
            }
            for status: HTTPResponseStatus in [.created, .ok] {
                try await app.test(.POST, staging, beforeRequest: { add(ownerToken.plaintext, candidate, &$0) }) { result async throws in
                    XCTAssertEqual(result.status, status)
                    let receipt = try result.content.decode(ReleaseProvenanceStore.CandidateEvidenceReceipt.self)
                    XCTAssertEqual(receipt.archiveSHA256, archive)
                    XCTAssertEqual(receipt.provenanceSHA256, digest)
                    XCTAssertEqual(receipt.sbomSHA256, sbomDigest)
                }
            }
            let staged = try await AuditEvent.query(on: app.db).filter(\.$action == "trusted_publishing.candidate_evidence.staged").count()
            XCTAssertEqual(staged, 1)
            let beforeRelease = try await Release.query(on: app.db).count()
            XCTAssertEqual(beforeRelease, 0)

            try await app.test(.GET, path, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            let release = try Release(packageID: packageID, version: SemanticVersion("1.0.0"))
            try await release.create(on: app.db)
            let releaseID = try release.requireID()
            try await Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: archive, byteSize: 3, storageKey: "archive.zip")
                .create(on: app.db)
            try await app.test(.GET, path) { result async in
                XCTAssertEqual(result.status, .unauthorized)
            }
            try await app.test(.GET, path, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async throws in
                XCTAssertEqual(result.status, .ok)
                let inventory = try result.content.decode(ReleaseProvenanceStore.Inventory.self)
                XCTAssertTrue(inventory.entries.isEmpty)
                XCTAssertNil(inventory.publishAuthorization)
                XCTAssertNil(inventory.policyEvaluation)
            }

            try await app.test(.POST, staging, beforeRequest: { add(ownerToken.plaintext, candidate, &$0) }) { result async in
                XCTAssertEqual(result.status, .conflict)
            }
            try await app.test(.POST, path, beforeRequest: { add(memberToken.plaintext, bytes, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            let foreignArchive = try Self.envelope(checksum: String(repeating: "a", count: 64), signer: signer)
            try await app.test(.POST, path, beforeRequest: { add(ownerToken.plaintext, foreignArchive, &$0) }) { result async in
                XCTAssertEqual(result.status, .unprocessableEntity)
            }

            let sql = try PublishJobs.sql(app.db)
            try await sql.raw("""
                CREATE FUNCTION deny_provenance_audit() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    IF NEW.action = 'trusted_publishing.provenance.verified' THEN RAISE EXCEPTION 'fixture failure'; END IF;
                    RETURN NEW;
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER deny_provenance_audit BEFORE INSERT ON audit_events FOR EACH ROW EXECUTE FUNCTION deny_provenance_audit()
                """).run()
            try await app.test(.POST, path, beforeRequest: { add(ownerToken.plaintext, bytes, &$0) }) { result async in
                XCTAssertEqual(result.status, .internalServerError)
            }
            let rolledBack = try await sql.raw("SELECT document_sha256 FROM release_provenance").all()
            XCTAssertTrue(rolledBack.isEmpty)
            try await sql.raw("DROP TRIGGER deny_provenance_audit ON audit_events").run()
            try await sql.raw("DROP FUNCTION deny_provenance_audit()").run()

            for status: HTTPResponseStatus in [.created, .ok] {
                try await app.test(.POST, path, beforeRequest: { add(ownerToken.plaintext, bytes, &$0) }) { result async throws in
                    XCTAssertEqual(result.status, status)
                    let receipt = try result.content.decode(ReleaseProvenanceStore.Receipt.self)
                    XCTAssertEqual(receipt.documentSHA256, digest)
                    XCTAssertEqual(receipt.archiveSHA256, archive)
                }
            }
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "trusted_publishing.provenance.verified").count()
            XCTAssertEqual(audits, 1)
            try await app.test(.GET, readPath, beforeRequest: { add(memberToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.GET, readPath, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .ok)
                XCTAssertEqual(result.headers.first(name: .cacheControl), "private, no-store")
                XCTAssertEqual(Data(result.body.readableBytesView), bytes)
            }
            let sbomPath = "\(readPath)/sbom"
            try await app.test(.PUT, sbomPath, beforeRequest: { add(ownerToken.plaintext, inventory + Data(" ".utf8), &$0) }) { result async in
                XCTAssertEqual(result.status, .unprocessableEntity)
            }
            for status: HTTPResponseStatus in [.created, .ok] {
                try await app.test(.PUT, sbomPath, beforeRequest: { add(ownerToken.plaintext, inventory, &$0) }) { result async throws in
                    XCTAssertEqual(result.status, status)
                    let receipt = try result.content.decode(ReleaseProvenanceStore.SBOMReceipt.self)
                    XCTAssertEqual(receipt.documentSHA256, sbomDigest)
                    XCTAssertEqual(receipt.provenanceSHA256, digest)
                    XCTAssertEqual(receipt.archiveSHA256, archive)
                }
            }
            try await app.test(.GET, path, beforeRequest: { add(memberToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            let grant = try PackageGrant(organizationID: orgID, scopeID: scope.requireID(), packageID: packageID,
                subject: .member(membership.requireID()), permission: .read)
            try await grant.create(on: app.db)
            try await app.test(.GET, path, beforeRequest: { add(memberToken.plaintext, nil, &$0) }) { result async throws in
                XCTAssertEqual(result.status, .ok)
                XCTAssertEqual(result.headers.first(name: .cacheControl), "private, no-store")
                let entries = try result.content.decode(ReleaseProvenanceStore.Inventory.self).entries
                XCTAssertEqual(entries.count, 1)
                let entry = try XCTUnwrap(entries.first)
                XCTAssertEqual(entry.provenance.documentSHA256, digest)
                XCTAssertEqual(entry.provenance.archiveSHA256, archive)
                XCTAssertEqual(entry.sbom?.documentSHA256, sbomDigest)
                XCTAssertEqual(entry.sbom?.provenanceSHA256, digest)
            }
            try await grant.delete(on: app.db)
            try await app.test(.GET, path, beforeRequest: { add(memberToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            let linkAudits = try await AuditEvent.query(on: app.db).filter(\.$action == "trusted_publishing.sbom.linked").count()
            XCTAssertEqual(linkAudits, 1)
            try await app.test(.GET, sbomPath, beforeRequest: { add(memberToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.GET, sbomPath, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .ok)
                XCTAssertEqual(Data(result.body.readableBytesView), inventory)
            }
            let quarantine = ReleaseQuarantine()
            quarantine.id = releaseID
            quarantine.createdAt = Date()
            try await quarantine.create(on: app.db)
            try await app.test(.GET, path, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.GET, readPath, beforeRequest: { add(ownerToken.plaintext, nil, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await app.test(.POST, path, beforeRequest: { add(ownerToken.plaintext, bytes, &$0) }) { result async in
                XCTAssertEqual(result.status, .notFound)
            }
            try await quarantine.delete(on: app.db)
            let mutations: [SQLQueryString] = [
                "UPDATE release_provenance SET builder_id = 'replace'", "DELETE FROM release_provenance", "TRUNCATE release_provenance, release_sboms",
                "UPDATE release_sboms SET linked_at = now()", "DELETE FROM release_sboms", "TRUNCATE release_sboms",
            ]
            for mutation in mutations {
                do {
                    try await sql.raw(mutation).run()
                    XCTFail("Evidence mutation should fail")
                } catch let error as PSQLError {
                    XCTAssertEqual(error.serverInfo?[.sqlState], "42501")
                }
            }
        }
    }

    private static let source = "git+https://github.com/fixture/project@refs/tags/v1.0.0"
    private static let buildID = "https://builder.example.invalid/swift"
    private static let commit = String(repeating: "b", count: 40)

    private static func configuration(package: UUID, key: P256.Signing.PrivateKey) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            ["packageID": package.uuidString, "version": "1.0.0", "publicKey": key.publicKey.x963Representation.base64EncodedString(),
             "builderID": buildID, "buildType": buildID, "sourceURI": source, "sourceCommit": commit, "externalParameters": [:]],
        ])
    }

    private static func envelope(checksum: String, signer: P256.Signing.PrivateKey, sbomDigest: String? = nil) throws -> Data {
        var subjects: [[String: Any]] = [["digest": ["sha256": checksum]]]
        if let sbomDigest { subjects.append(["name": "sbom.cdx.json", "digest": ["sha256": sbomDigest]]) }

        let payload = try JSONSerialization.data(withJSONObject: [
            "_type": "https://in-toto.io/Statement/v1", "predicateType": "https://slsa.dev/provenance/v1",
            "subject": subjects, "predicate": [
                "runDetails": ["builder": ["id": buildID]],
                "buildDefinition": ["buildType": buildID, "resolvedDependencies": [["uri": source, "digest": ["gitCommit": commit]]]],
            ],
        ])
        let type = "application/vnd.in-toto+json"
        let signature = try signer.signature(for: Data("DSSEv1 \(type.utf8.count) \(type) \(payload.count) ".utf8) + payload)
        return try JSONSerialization.data(withJSONObject: [
            "payloadType": type, "payload": payload.base64EncodedString(),
            "signatures": [["sig": signature.rawRepresentation.base64EncodedString()]],
        ])
    }
}
