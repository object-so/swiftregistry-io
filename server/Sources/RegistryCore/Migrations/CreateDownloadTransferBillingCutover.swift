import FluentKit
import SQLKit

public struct CreateDownloadTransferBillingCutover: AsyncMigration {
    public init() {}

    enum RevertError: Error { case cutoverScheduled }

    public func prepare(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            try await sql.raw("""
                ALTER TABLE download_transfer_references
                  ADD COLUMN billing_environment TEXT CHECK (billing_environment IN ('test', 'live')),
                  ADD COLUMN usage_authorization_id UUID
                """).run()
            try await sql.raw("""
                CREATE TABLE download_transfer_billing_cutover (
                  singleton BOOLEAN PRIMARY KEY DEFAULT TRUE CHECK (singleton),
                  effective_at TIMESTAMPTZ NOT NULL CHECK (mod(extract(epoch FROM effective_at), 600) = 0)
                )
                """).run()
            try await sql.raw("""
                CREATE FUNCTION protect_download_billing_cutover() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                  IF TG_OP <> 'INSERT' THEN
                    RAISE EXCEPTION 'download billing cutover is immutable';
                  END IF;
                  IF NEW.effective_at <= clock_timestamp() THEN
                    RAISE EXCEPTION 'download billing cutover must be prospective';
                  END IF;
                  RETURN NEW;
                END $$;
                """).run()
            try await sql.raw("""
                CREATE TRIGGER protect_download_billing_cutover
                BEFORE INSERT OR UPDATE OR DELETE ON download_transfer_billing_cutover
                FOR EACH ROW EXECUTE FUNCTION protect_download_billing_cutover()
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            try await sql.raw("LOCK TABLE download_transfer_billing_cutover IN ACCESS EXCLUSIVE MODE").run()
            // Dropping a scheduled date could silently resume estimated billing.
            guard try await sql.raw("SELECT singleton FROM download_transfer_billing_cutover").first() == nil else {
                throw RevertError.cutoverScheduled
            }
            try await sql.raw("DROP TABLE download_transfer_billing_cutover").run()
            try await sql.raw("DROP FUNCTION protect_download_billing_cutover()").run()
            try await sql.raw("""
                ALTER TABLE download_transfer_references
                  DROP COLUMN billing_environment, DROP COLUMN usage_authorization_id
                """).run()
        }
    }
}
