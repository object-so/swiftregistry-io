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

    struct Inventory: Content {
        struct Entry: Content {
            let provenance: Receipt
            let sbom: SBOMReceipt?
        }

        let entries: [Entry]
        let policyEvaluation: PolicyEvaluation?
    }

    struct PolicyEvaluation: Content {
        enum Decision: String, Codable, Sendable { case allow, observe, warn }

        let decision: Decision
        let evaluatedAt: Date
    }

    private struct RecordedEvaluation: Decodable {
        let decision: PolicyEvaluation.Decision
        let evaluatedAt: Date
        let archiveSHA256: String
    }

    struct CandidateEvidenceInput: Content {
        let archiveSHA256: String
        let provenance: Data
        let sbom: Data
    }

    struct CandidateEvidenceReceipt: Content {
        let candidateID: UUID
        let archiveSHA256: String
        let provenanceSHA256: String
        let sbomSHA256: String
        let expiresAt: Date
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

    func stage(org: UUID, caller: UUID, release: Coordinates, input: CandidateEvidenceInput,
               configuration: ReleaseProvenanceConfiguration) async throws -> (receipt: CandidateEvidenceReceipt, created: Bool) {
        guard input.provenance.count <= BuildProvenance.maximumEnvelopeBytes,
              input.sbom.count <= CycloneDXEvidence.maximumDocumentBytes else { throw Abort(.payloadTooLarge) }

        // Validate the signed documents before taking the write locks, then confirm current ownership in the write transaction.
        let package = try await FluentSigningStore.package(database, org: org, caller: caller, scope: release.scope, name: release.name)
        let packageID = try package.requireID(), version = try Self.version(release.version)
        let scopeID = package.$scope.id
        guard let verifier = configuration.profile(package: packageID, version: version) else { throw SigningStoreError.notFound }
        let linked: CycloneDXEvidence.Linked
        let builder: String
        do {
            let verified = try verifier.verify(input.provenance, archiveSHA256: input.archiveSHA256)
            linked = try CycloneDXEvidence.link(input.sbom, to: verified)
            builder = verified.builderID
        }
        catch CycloneDXSchema.Failure.unavailable { throw Abort(.serviceUnavailable) }
        catch { throw SigningStoreError.invalidInput }

        return try await database.transaction { tx in
            let sql = try PublishJobs.sql(tx)
            guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: caller) FOR KEY SHARE").first() != nil
            else { throw SigningStoreError.notFound }
            try await FluentSigningStore.authorize(tx, org: org, caller: caller, write: true)
            guard try await sql.raw("""
                SELECT id FROM scopes WHERE id = \(bind: scopeID) AND organization_id = \(bind: org) FOR SHARE
                """).first() != nil,
                  try await sql.raw("""
                      SELECT id FROM packages WHERE id = \(bind: packageID) AND scope_id = \(bind: scopeID) FOR UPDATE
                      """).first() != nil else { throw SigningStoreError.notFound }
            guard try await sql.raw("""
                SELECT id FROM releases WHERE package_id = \(bind: packageID) AND version = \(bind: version)
                """).first() == nil else { throw SigningStoreError.conflict }
            try await sql.raw("""
                DELETE FROM candidate_release_evidence WHERE package_id = \(bind: packageID) AND expires_at <= now()
                """).run()
            if let existing = try await sql.raw("""
                SELECT id, expires_at, builder_id FROM candidate_release_evidence WHERE package_id = \(bind: packageID)
                  AND version = \(bind: version) AND archive_sha256 = \(bind: linked.archiveSHA256)
                  AND provenance_sha256 = \(bind: linked.provenanceSHA256) AND sbom_sha256 = \(bind: linked.documentSHA256)
                  AND provenance = \(bind: input.provenance) AND sbom = \(bind: input.sbom)
                """).first() {
                if try existing.decode(column: "builder_id", as: String?.self) == nil {
                    try await sql.raw("""
                        UPDATE candidate_release_evidence SET builder_id = \(bind: builder) WHERE package_id = \(bind: packageID)
                          AND version = \(bind: version) AND archive_sha256 = \(bind: linked.archiveSHA256)
                          AND provenance_sha256 = \(bind: linked.provenanceSHA256) AND builder_id IS NULL
                        """).run()
                }
                let expires = try existing.decode(column: "expires_at", as: Date.self)
                return (try .init(candidateID: existing.decode(column: "id", as: UUID.self), archiveSHA256: linked.archiveSHA256,
                    provenanceSHA256: linked.provenanceSHA256, sbomSHA256: linked.documentSHA256, expiresAt: expires), false)
            }
            guard try await sql.raw("""
                SELECT 1 FROM candidate_release_evidence WHERE package_id = \(bind: packageID) OFFSET 15 LIMIT 1
                """).first() == nil else { throw SigningStoreError.limitExceeded }
            guard let stored = try await sql.raw("""
                INSERT INTO candidate_release_evidence
                    (package_id, version, archive_sha256, provenance_sha256, sbom_sha256, provenance, sbom, builder_id)
                VALUES (\(bind: packageID), \(bind: version), \(bind: linked.archiveSHA256), \(bind: linked.provenanceSHA256),
                        \(bind: linked.documentSHA256), \(bind: input.provenance), \(bind: input.sbom), \(bind: builder))
                ON CONFLICT DO NOTHING RETURNING id, expires_at
                """).first() else { throw SigningStoreError.conflict }
            try await FluentOrgStore(database: tx, clientIP: clientIP).recordAudit(on: tx, org: org, caller: caller,
                subject: packageID.uuidString, action: "trusted_publishing.candidate_evidence.staged", detail: linked.provenanceSHA256)
            let expires = try stored.decode(column: "expires_at", as: Date.self)
            return (try .init(candidateID: stored.decode(column: "id", as: UUID.self), archiveSHA256: linked.archiveSHA256,
                provenanceSHA256: linked.provenanceSHA256, sbomSHA256: linked.documentSHA256, expiresAt: expires), true)
        }
    }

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

    func inventory(org: UUID, caller: UUID, release: Coordinates) async throws -> Inventory {
        try await database.transaction { tx in
            let sql = try PublishJobs.sql(tx)
            try await FluentSigningStore.authorize(tx, org: org, caller: caller)
            let package = try await FluentSigningStore.package(tx, org: org, caller: caller, scope: release.scope, name: release.name)
            let packageID = try package.requireID(), version = try Self.version(release.version)
            let rows = try await sql.raw("""
                SELECT a.checksum AS archive_sha256, e.document_sha256, e.builder_id, e.verified_at,
                       bom.document_sha256 AS sbom_sha256, bom.linked_at, evaluation.detail AS policy_evaluation
                FROM releases r
                JOIN artifacts a ON a.release_id = r.id AND a.kind = 'source_archive'
                JOIN packages p ON p.id = r.package_id
                JOIN scopes s ON s.id = p.scope_id AND s.organization_id = \(bind: org)
                LEFT JOIN release_provenance e ON e.release_id = r.id AND e.archive_sha256 = a.checksum
                LEFT JOIN release_sboms bom ON bom.release_id = e.release_id AND bom.provenance_sha256 = e.document_sha256
                LEFT JOIN audit_events evaluation ON evaluation.id = r.supply_chain_policy_audit_id
                  AND evaluation.organization_id = s.organization_id AND evaluation.action = 'publish.supply_chain_policy.evaluated'
                  AND evaluation.outcome IN ('success', 'warning')
                WHERE p.id = \(bind: packageID) AND r.version = \(bind: version) AND NOT r.is_yanked
                  AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = r.id)
                ORDER BY e.verified_at DESC, e.document_sha256
                """).all()
            guard let release = rows.first else { throw SigningStoreError.notFound }
            let archive = try release.decode(column: "archive_sha256", as: String.self)
            let policy = try release.decode(column: "policy_evaluation", as: String?.self).flatMap { detail -> PolicyEvaluation? in
                guard let recorded = try? JSONDecoder().decode(RecordedEvaluation.self, from: Data(detail.utf8)),
                      recorded.archiveSHA256 == archive else { return nil }
                return .init(decision: recorded.decision, evaluatedAt: recorded.evaluatedAt)
            }
            let entries = try rows.compactMap { row -> Inventory.Entry? in
                guard let digest = try row.decode(column: "document_sha256", as: String?.self) else { return nil }
                let provenance = try row.decode(model: Evidence.self).receipt
                let sbom = try row.decode(column: "sbom_sha256", as: String?.self).map { sbomDigest in
                    try SBOMReceipt(documentSHA256: sbomDigest, provenanceSHA256: digest,
                        archiveSHA256: provenance.archiveSHA256, linkedAt: row.decode(column: "linked_at", as: Date.self))
                }
                return .init(provenance: provenance, sbom: sbom)
            }
            return .init(entries: entries, policyEvaluation: policy)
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
