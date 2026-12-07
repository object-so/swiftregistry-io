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
            guard let archive = try await sql.raw("""
                SELECT r.id AS release_id, a.checksum FROM releases r
                JOIN artifacts a ON a.release_id = r.id AND a.kind = 'source_archive'
                JOIN packages p ON p.id = r.package_id
                JOIN scopes s ON s.id = p.scope_id AND s.organization_id = \(bind: org)
                WHERE p.id = \(bind: packageID) AND r.version = \(bind: version) AND NOT r.is_yanked
                  AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = r.id)
                FOR UPDATE OF r FOR SHARE OF a, p, s
                """).first(decoding: Archive.self),
                  let verifier = configuration.profile(package: packageID, version: version) else { throw SigningStoreError.notFound }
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

    func document(org: UUID, caller: UUID, release: Coordinates, digest: String) async throws -> Data {
        try await database.transaction { tx in
            let sql = try PublishJobs.sql(tx)
            try await FluentSigningStore.authorize(tx, org: org, caller: caller)
            let package = try await FluentSigningStore.package(tx, org: org, caller: caller, scope: release.scope, name: release.name)
            let packageID = try package.requireID(), version = try Self.version(release.version)
            guard let row = try await sql.raw("""
                SELECT e.document FROM release_provenance e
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

    private static func version(_ value: String) throws -> String {
        guard let version = try? SemanticVersion(value) else { throw SigningStoreError.invalidInput }
        return version.precedenceDescription
    }
}
