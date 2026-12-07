import FluentKit
import SQLKit

public struct CreatePublishSupplyChainPolicy: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            try await sql.raw("""
                ALTER TABLE candidate_release_evidence ADD COLUMN builder_id TEXT
                CHECK (octet_length(builder_id) BETWEEN 1 AND 1024)
                """).run()
            try await sql.raw("""
                CREATE TABLE package_supply_chain_policies (
                    package_id UUID PRIMARY KEY REFERENCES packages(id) ON DELETE CASCADE,
                    mode TEXT NOT NULL CHECK (mode IN ('monitor', 'warn', 'enforce')),
                    max_age_seconds INTEGER NOT NULL CHECK (max_age_seconds > 0),
                    reject_advisories BOOLEAN NOT NULL,
                    prohibited_licenses TEXT[] NOT NULL CHECK (cardinality(prohibited_licenses) <= 1000)
                )
                """).run()
            try await sql.raw("""
                CREATE FUNCTION lock_supply_chain_policy_package() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    IF TG_OP = 'UPDATE' AND OLD.package_id <> NEW.package_id THEN
                        RAISE EXCEPTION 'policy package is immutable' USING ERRCODE = '42501';
                    END IF;
                    IF TG_OP = 'DELETE' THEN
                        PERFORM id FROM packages WHERE id = OLD.package_id FOR UPDATE;
                        RETURN OLD;
                    END IF;
                    PERFORM id FROM packages WHERE id = NEW.package_id FOR UPDATE;
                    RETURN NEW;
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER lock_supply_chain_policy_package BEFORE INSERT OR UPDATE OR DELETE
                ON package_supply_chain_policies FOR EACH ROW EXECUTE FUNCTION lock_supply_chain_policy_package()
                """).run()
            try await sql.raw("""
                CREATE TABLE candidate_supply_chain_reports (
                    package_id UUID NOT NULL,
                    version TEXT NOT NULL,
                    archive_sha256 TEXT NOT NULL,
                    provenance_sha256 TEXT NOT NULL,
                    source TEXT NOT NULL CHECK (source IN ('osv', 'cyclonedx')),
                    queried_at TIMESTAMPTZ NOT NULL,
                    data_updated_at TIMESTAMPTZ,
                    source_available BOOLEAN NOT NULL,
                    coverage_complete BOOLEAN NOT NULL,
                    identifiers TEXT[] NOT NULL CHECK (cardinality(identifiers) <= 10000),
                    PRIMARY KEY (package_id, version, archive_sha256, provenance_sha256, source),
                    FOREIGN KEY (package_id, version, archive_sha256, provenance_sha256)
                        REFERENCES candidate_release_evidence ON DELETE CASCADE
                )
                """).run()
            try await sql.raw("""
                CREATE TABLE candidate_supply_chain_exceptions (
                    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
                    package_id UUID NOT NULL,
                    version TEXT NOT NULL,
                    archive_sha256 TEXT NOT NULL,
                    provenance_sha256 TEXT NOT NULL,
                    source TEXT NOT NULL CHECK (source IN ('osv', 'cyclonedx')),
                    identifier TEXT NOT NULL CHECK (octet_length(identifier) BETWEEN 1 AND 256),
                    reason TEXT NOT NULL CHECK (octet_length(reason) BETWEEN 1 AND 500),
                    approved_by UUID NOT NULL REFERENCES operator_accounts(id),
                    approved_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    expires_at TIMESTAMPTZ NOT NULL,
                    revoked_at TIMESTAMPTZ,
                    CHECK (expires_at > approved_at),
                    FOREIGN KEY (package_id, version, archive_sha256, provenance_sha256)
                        REFERENCES candidate_release_evidence ON DELETE CASCADE
                )
                """).run()
            try await sql.raw("""
                CREATE INDEX candidate_supply_chain_exceptions_lookup
                ON candidate_supply_chain_exceptions (package_id, version, archive_sha256, provenance_sha256)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            for statement: SQLQueryString in ["DROP TABLE candidate_supply_chain_exceptions", "DROP TABLE candidate_supply_chain_reports",
                "DROP TABLE package_supply_chain_policies", "DROP FUNCTION lock_supply_chain_policy_package()",
                "ALTER TABLE candidate_release_evidence DROP COLUMN builder_id"] {
                try await sql.raw(statement).run()
            }
        }
    }
}
