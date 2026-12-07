import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct ReleaseProvenanceStore {
    struct Coordinates: Sendable {
        let scope: String
        let name: String
        let version: String
    }

    struct Receipt: Content {
        let documentSHA256: String
        let archiveSHA256: String
        let builderID: String
        let verifiedAt: Date
    }

    struct SBOMReceipt: Content {
        let documentSHA256: String
        let provenanceSHA256: String
        let archiveSHA256: String
        let linkedAt: Date
    }

    private struct Archive: Decodable {
        let release_id: UUID
        let checksum: String
    }

    private struct Evidence: Decodable {
        let document_sha256: String
        let archive_sha256: String
        let builder_id: String
        let verified_at: Date

        var receipt: Receipt {
            .init(documentSHA256: document_sha256, archiveSHA256: archive_sha256,
                  builderID: builder_id, verifiedAt: verified_at)
        }
    }

    let database: any Database
    let clientIP: String?

    func submit(org: UUID, caller: UUID, release: Coordinates, document: Data,
                configuration: ReleaseProvenanceConfiguration) async throws -> (receipt: Receipt, created: Bool) {
        try await database.transaction { tx in
            let sql = try PublishJobs.sql(tx)
            try await FluentSigningStore.authorize(tx, org: org, caller: caller, write: true)
            let package = try await FluentSigningStore.package(tx, org: org, caller: caller, scope: release.scope, name: release.name)
            let packageID = try package.requireID(), version = try Self.version(release.version)
            let archive = try await Self.lockedArchive(sql, org: org, package: packageID, version: version)
            guard let verifier = configuration.profile(package: packageID, version: version) else { throw SigningStoreError.notFound }
            let verified: BuildProvenance.Verified
            do { verified = try verifier.verify(document, archiveSHA256: archive.checksum) }
            catch { throw SigningStoreError.invalidInput }

            if let existing = try await sql.raw("""
                SELECT document_sha256, archive_sha256, builder_id, verified_at FROM release_provenance
                WHERE release_id = \(bind: archive.release_id) AND document_sha256 = \(bind: verified.documentSHA256)
                  AND archive_sha256 = \(bind: archive.checksum) AND document = \(bind: document)
                """).first(decoding: Evidence.self) { return (existing.receipt, false) }
            guard try await sql.raw("""
                SELECT 1 FROM release_provenance WHERE release_id = \(bind: archive.release_id) OFFSET 15 LIMIT 1
                """).first() == nil else { throw SigningStoreError.limitExceeded }
            guard let stored = try await sql.raw("""
                INSERT INTO release_provenance (release_id, document_sha256, archive_sha256, document, builder_id)
                VALUES (\(bind: archive.release_id), \(bind: verified.documentSHA256), \(bind: verified.archiveSHA256),
                        \(bind: document), \(bind: verified.builderID))
                ON CONFLICT DO NOTHING RETURNING document_sha256, archive_sha256, builder_id, verified_at
                """).first(decoding: Evidence.self) else { throw SigningStoreError.conflict }
            try await FluentOrgStore(database: tx, clientIP: clientIP).recordAudit(on: tx, org: org, caller: caller,
                subject: archive.release_id.uuidString, action: "trusted_publishing.provenance.verified", detail: verified.documentSHA256)
            return (stored.receipt, true)
        }
    }

    func submitSBOM(org: UUID, caller: UUID, release: Coordinates, provenanceDigest: String, document: Data,
                    configuration: ReleaseProvenanceConfiguration) async throws -> (receipt: SBOMReceipt, created: Bool) {
        try await database.transaction { tx in
            let sql = try PublishJobs.sql(tx)
            try await FluentSigningStore.authorize(tx, org: org, caller: caller, write: true)
            let package = try await FluentSigningStore.package(tx, org: org, caller: caller, scope: release.scope, name: release.name)
            let packageID = try package.requireID(), version = try Self.version(release.version)
            let archive = try await Self.lockedArchive(sql, org: org, package: packageID, version: version)
            guard let verifier = configuration.profile(package: packageID, version: version),
                  let evidence = try await sql.raw("""
                      SELECT document FROM release_provenance
                      WHERE release_id = \(bind: archive.release_id) AND document_sha256 = \(bind: provenanceDigest)
                        AND archive_sha256 = \(bind: archive.checksum)
                      """).first() else { throw SigningStoreError.notFound }

            let proof = try evidence.decode(column: "document", as: Data.self)
            let linked: CycloneDXEvidence.Linked
            do { linked = try CycloneDXEvidence.link(document, to: verifier.verify(proof, archiveSHA256: archive.checksum)) }
            catch CycloneDXSchema.Failure.unavailable { throw Abort(.serviceUnavailable) }
            catch { throw SigningStoreError.invalidInput }

            let inserted = try await sql.raw("""
                INSERT INTO release_sboms (release_id, provenance_sha256, document_sha256, document)
                VALUES (\(bind: archive.release_id), \(bind: linked.provenanceSHA256), \(bind: linked.documentSHA256), \(bind: document))
                ON CONFLICT DO NOTHING RETURNING linked_at
                """).first()
            let stored: any SQLRow
            if let inserted {
                stored = inserted
                try await FluentOrgStore(database: tx, clientIP: clientIP).recordAudit(on: tx, org: org, caller: caller,
                    subject: archive.release_id.uuidString, action: "trusted_publishing.sbom.linked", detail: linked.documentSHA256)
            } else {
                guard let previous = try await sql.raw("""
                    SELECT linked_at FROM release_sboms
                    WHERE release_id = \(bind: archive.release_id) AND provenance_sha256 = \(bind: linked.provenanceSHA256)
                      AND document_sha256 = \(bind: linked.documentSHA256) AND document = \(bind: document)
                    """).first() else { throw SigningStoreError.conflict }
                stored = previous
            }
            let receipt = try SBOMReceipt(documentSHA256: linked.documentSHA256, provenanceSHA256: linked.provenanceSHA256,
                archiveSHA256: linked.archiveSHA256, linkedAt: stored.decode(column: "linked_at", as: Date.self))
            return (receipt, inserted != nil)
        }
    }

    func document(org: UUID, caller: UUID, release: Coordinates, digest: String, sbom: Bool = false) async throws -> Data {
        try await database.transaction { tx in
            let sql = try PublishJobs.sql(tx)
            try await FluentSigningStore.authorize(tx, org: org, caller: caller)
            let package = try await FluentSigningStore.package(tx, org: org, caller: caller, scope: release.scope, name: release.name)
            let packageID = try package.requireID(), version = try Self.version(release.version)
            let source: SQLQueryString = sbom
                ? "SELECT bom.document FROM release_provenance e JOIN release_sboms bom ON bom.release_id = e.release_id AND bom.provenance_sha256 = e.document_sha256"
                : "SELECT e.document FROM release_provenance e"
            guard let row = try await sql.raw("""
                \(source)
                JOIN releases r ON r.id = e.release_id
                JOIN artifacts a ON a.release_id = r.id AND a.kind = 'source_archive' AND a.checksum = e.archive_sha256
                JOIN packages p ON p.id = r.package_id
                JOIN scopes s ON s.id = p.scope_id AND s.organization_id = \(bind: org)
                WHERE p.id = \(bind: packageID) AND r.version = \(bind: version) AND NOT r.is_yanked
                  AND e.document_sha256 = \(bind: digest)
                  AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = r.id)
                """).first() else { throw SigningStoreError.notFound }
            return try row.decode(column: "document", as: Data.self)
        }
    }

    private static func lockedArchive(_ sql: any SQLDatabase, org: UUID, package: UUID, version: String) async throws -> Archive {
        guard let archive = try await sql.raw("""
            SELECT r.id AS release_id, a.checksum FROM releases r
            JOIN artifacts a ON a.release_id = r.id AND a.kind = 'source_archive'
            JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id AND s.organization_id = \(bind: org)
            WHERE p.id = \(bind: package) AND r.version = \(bind: version) AND NOT r.is_yanked
              AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = r.id)
            FOR UPDATE OF r FOR SHARE OF a, p, s
            """).first(decoding: Archive.self) else {
            throw SigningStoreError.notFound
        }
        return archive
    }

    private static func version(_ value: String) throws -> String {
        guard let version = try? SemanticVersion(value) else { throw SigningStoreError.invalidInput }
        return version.precedenceDescription
    }
}
