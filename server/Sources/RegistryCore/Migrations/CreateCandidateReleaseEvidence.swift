import FluentKit
import SQLKit

public struct CreateCandidateReleaseEvidence: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
        try await sql.raw("""
            CREATE TABLE candidate_release_evidence (
                package_id UUID NOT NULL REFERENCES packages(id) ON DELETE CASCADE,
                version TEXT NOT NULL,
                archive_sha256 TEXT NOT NULL CHECK (archive_sha256 ~ '^[0-9a-f]{64}$'),
                provenance_sha256 TEXT NOT NULL,
                sbom_sha256 TEXT NOT NULL,
                provenance BYTEA NOT NULL CHECK (octet_length(provenance) BETWEEN 1 AND 1048576),
                sbom BYTEA NOT NULL CHECK (octet_length(sbom) BETWEEN 1 AND 4194304),
                verified_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                expires_at TIMESTAMPTZ NOT NULL DEFAULT (now() + interval '24 hours'),
                PRIMARY KEY (package_id, version, archive_sha256, provenance_sha256),
                CHECK (provenance_sha256 = encode(sha256(provenance), 'hex')),
                CHECK (sbom_sha256 = encode(sha256(sbom), 'hex')),
                CHECK (expires_at > verified_at)
            )
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema("candidate_release_evidence").delete()
    }
}
