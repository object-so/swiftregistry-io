import FluentKit
import SQLKit

public struct IdentifySupplyChainReviewEvidence: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            try await sql.raw("""
                ALTER TABLE candidate_release_evidence ADD COLUMN id UUID NOT NULL DEFAULT gen_random_uuid() UNIQUE
                """).run()
            try await sql.raw("""
                ALTER TABLE candidate_supply_chain_reports ADD COLUMN revision UUID NOT NULL DEFAULT gen_random_uuid() UNIQUE
                """).run()
            try await sql.raw("""
                ALTER TABLE candidate_supply_chain_exceptions ADD COLUMN approved_report_revision UUID
                """).run()
            try await sql.raw("""
                CREATE TABLE supply_chain_exception_history (
                    exception_id UUID PRIMARY KEY,
                    candidate_id UUID NOT NULL,
                    org_id UUID NOT NULL,
                    package_id UUID NOT NULL,
                    version TEXT NOT NULL,
                    archive_sha256 TEXT NOT NULL,
                    provenance_sha256 TEXT NOT NULL,
                    sbom_sha256 TEXT NOT NULL,
                    report_revision UUID NOT NULL,
                    source TEXT NOT NULL,
                    identifier TEXT NOT NULL,
                    expires_at TIMESTAMPTZ NOT NULL
                )
                """).run()
            try await sql.raw("""
                CREATE TRIGGER guard_supply_chain_exception_history BEFORE UPDATE OR DELETE ON supply_chain_exception_history
                FOR EACH ROW EXECUTE FUNCTION operator_audit_append_only()
                """).run()
            try await sql.raw("""
                CREATE TRIGGER guard_supply_chain_exception_history_truncate BEFORE TRUNCATE ON supply_chain_exception_history
                FOR EACH STATEMENT EXECUTE FUNCTION operator_audit_append_only()
                """).run()
            try await sql.raw("""
                CREATE FUNCTION rotate_supply_chain_report_revision() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    NEW.revision := gen_random_uuid();
                    RETURN NEW;
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER rotate_supply_chain_report_revision BEFORE UPDATE ON candidate_supply_chain_reports
                FOR EACH ROW EXECUTE FUNCTION rotate_supply_chain_report_revision()
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            for statement: SQLQueryString in [
                "DROP TRIGGER rotate_supply_chain_report_revision ON candidate_supply_chain_reports",
                "DROP FUNCTION rotate_supply_chain_report_revision()",
                "DROP TABLE supply_chain_exception_history",
                "ALTER TABLE candidate_supply_chain_exceptions DROP COLUMN approved_report_revision",
                "ALTER TABLE candidate_supply_chain_reports DROP COLUMN revision",
                "ALTER TABLE candidate_release_evidence DROP COLUMN id",
            ] {
                try await sql.raw(statement).run()
            }
        }
    }
}
