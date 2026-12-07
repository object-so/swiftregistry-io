import FluentKit
import SQLKit

public struct CreateReleaseSBOM: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            try await sql.raw("""
                CREATE TABLE release_sboms (
                    release_id UUID NOT NULL,
                    provenance_sha256 TEXT NOT NULL,
                    document_sha256 TEXT NOT NULL,
                    document BYTEA NOT NULL CHECK (octet_length(document) BETWEEN 1 AND 4194304),
                    linked_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    PRIMARY KEY (release_id, provenance_sha256),
                    FOREIGN KEY (release_id, provenance_sha256)
                        REFERENCES release_provenance(release_id, document_sha256) ON DELETE CASCADE,
                    CHECK (document_sha256 = encode(sha256(document), 'hex'))
                )
                """).run()
            try await sql.raw("""
                CREATE TRIGGER release_sbom_row_guard BEFORE UPDATE OR DELETE ON release_sboms
                FOR EACH ROW EXECUTE FUNCTION guard_release_provenance()
                """).run()
            try await sql.raw("""
                CREATE TRIGGER release_sbom_truncate_guard BEFORE TRUNCATE ON release_sboms
                FOR EACH STATEMENT EXECUTE FUNCTION guard_release_provenance()
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema("release_sboms").delete()
    }
}
