import FluentKit
import SQLKit

public struct CreateReleaseProvenance: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            try await sql.raw("""
                CREATE TABLE release_provenance (
                    release_id UUID NOT NULL REFERENCES releases(id) ON DELETE CASCADE,
                    document_sha256 TEXT NOT NULL,
                    archive_sha256 TEXT NOT NULL CHECK (archive_sha256 ~ '^[0-9a-f]{64}$'),
                    document BYTEA NOT NULL CHECK (octet_length(document) BETWEEN 1 AND 1048576),
                    builder_id TEXT NOT NULL CHECK (octet_length(builder_id) BETWEEN 1 AND 1024),
                    verified_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    PRIMARY KEY (release_id, document_sha256),
                    CHECK (document_sha256 = encode(sha256(document), 'hex'))
                )
                """).run()
            try await sql.raw("""
                CREATE FUNCTION guard_release_provenance() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    IF TG_OP = 'DELETE' THEN
                        IF NOT EXISTS (SELECT 1 FROM releases WHERE id = OLD.release_id) THEN
                            RETURN OLD;
                        END IF;
                    END IF;
                    RAISE EXCEPTION 'release provenance is immutable' USING ERRCODE = '42501';
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER release_provenance_row_guard BEFORE UPDATE OR DELETE ON release_provenance
                FOR EACH ROW EXECUTE FUNCTION guard_release_provenance()
                """).run()
            try await sql.raw("""
                CREATE TRIGGER release_provenance_truncate_guard BEFORE TRUNCATE ON release_provenance
                FOR EACH STATEMENT EXECUTE FUNCTION guard_release_provenance()
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            try await sql.raw("DROP TABLE release_provenance").run()
            try await sql.raw("DROP FUNCTION guard_release_provenance()").run()
        }
    }
}
