import FluentKit
import SQLKit

public struct CreateBillingUsageInvoices: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let statements = [
            "ALTER TABLE organization_subscriptions ADD COLUMN overage_enabled_at TIMESTAMPTZ NOT NULL DEFAULT NOW()",
            "ALTER TABLE organization_subscriptions ADD COLUMN usage_authorization_id UUID, ADD COLUMN usage_authorized_at TIMESTAMPTZ",
            "ALTER TABLE organization_subscriptions ADD CONSTRAINT usage_authorization_pair CHECK ((usage_authorization_id IS NULL) = (usage_authorized_at IS NULL))",
            "UPDATE organization_subscriptions SET usage_authorization_id = gen_random_uuid(), usage_authorized_at = overage_enabled_at WHERE tier = 'pro' AND status <> 'canceled' AND billing_key IS NOT NULL",
            """
            CREATE TABLE billing_usage_entries (
              id UUID PRIMARY KEY, source_key TEXT NOT NULL UNIQUE,
              organization_id UUID NOT NULL, usage_authorization_id UUID, environment TEXT NOT NULL CHECK (environment IN ('test','live')),
              bucket_start TIMESTAMPTZ NOT NULL, bytes BIGINT NOT NULL CHECK (bytes >= 0), created_at TIMESTAMPTZ NOT NULL
            )
            """,
            "CREATE INDEX billing_usage_month ON billing_usage_entries (environment, bucket_start, organization_id)",
            """
            CREATE FUNCTION immutable_usage_entry() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
              RAISE EXCEPTION 'immutable billing usage';
            END $$
            """,
            "CREATE TRIGGER immutable_usage_entry BEFORE UPDATE OR DELETE ON billing_usage_entries FOR EACH ROW EXECUTE FUNCTION immutable_usage_entry()",
            """
            CREATE TABLE billing_usage_invoices (
              id UUID PRIMARY KEY, organization_id UUID NOT NULL,
              usage_authorization_id UUID, environment TEXT NOT NULL CHECK (environment IN ('test','live')),
              period TEXT NOT NULL CHECK (period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
              revision INTEGER NOT NULL CHECK (revision > 0),
              period_start TIMESTAMPTZ NOT NULL, period_end TIMESTAMPTZ NOT NULL CHECK (period_end > period_start),
              transfer_bytes BIGINT NOT NULL CHECK (transfer_bytes >= 0),
              included_bytes BIGINT NOT NULL CHECK (included_bytes >= 0),
              rate_per_gb_won BIGINT NOT NULL CHECK (rate_per_gb_won > 0),
              previous_amount_won BIGINT NOT NULL CHECK (previous_amount_won >= 0),
              amount_won BIGINT NOT NULL CHECK (amount_won >= 0),
              collected_won BIGINT NOT NULL DEFAULT 0 CHECK (collected_won >= 0 AND collected_won <= amount_won),
              credited_won BIGINT NOT NULL DEFAULT 0 CHECK (credited_won >= 0 AND collected_won + credited_won <= amount_won),
              issued_at TIMESTAMPTZ NOT NULL,
              UNIQUE (organization_id, environment, period, revision)
            )
            """,
            """
            CREATE FUNCTION immutable_usage_invoice() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
              IF (NEW.organization_id, NEW.environment, NEW.usage_authorization_id, NEW.period, NEW.revision, NEW.period_start, NEW.period_end,
                  NEW.transfer_bytes, NEW.included_bytes, NEW.rate_per_gb_won, NEW.previous_amount_won, NEW.amount_won, NEW.issued_at)
                IS DISTINCT FROM
                 (OLD.organization_id, OLD.environment, OLD.usage_authorization_id, OLD.period, OLD.revision, OLD.period_start, OLD.period_end,
                  OLD.transfer_bytes, OLD.included_bytes, OLD.rate_per_gb_won, OLD.previous_amount_won, OLD.amount_won, OLD.issued_at) THEN
                RAISE EXCEPTION 'immutable usage invoice';
              END IF;
              RETURN NEW;
            END $$
            """,
            "CREATE TRIGGER immutable_usage_invoice BEFORE UPDATE ON billing_usage_invoices FOR EACH ROW EXECUTE FUNCTION immutable_usage_invoice()",
            """
            CREATE TABLE billing_usage_invoice_entries (
              entry_id UUID PRIMARY KEY REFERENCES billing_usage_entries(id),
              invoice_id UUID NOT NULL REFERENCES billing_usage_invoices(id) DEFERRABLE INITIALLY DEFERRED
            )
            """,
            "CREATE INDEX billing_usage_invoice_entry_invoice ON billing_usage_invoice_entries (invoice_id)",
            "CREATE TRIGGER immutable_usage_invoice_entry BEFORE UPDATE OR DELETE ON billing_usage_invoice_entries FOR EACH ROW EXECUTE FUNCTION immutable_usage_entry()",
            "CREATE INDEX billing_payment_invoice ON billing_payment_attempts ((request_json::jsonb->>'invoiceID')) WHERE request_json IS NOT NULL",
        ]
        for statement in statements { try await sql.raw(SQLQueryString(stringLiteral: statement)).run() }
    }
    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let statements = [
            "DROP TABLE billing_usage_invoice_entries",
            "DROP INDEX billing_payment_invoice", "DROP TABLE billing_usage_invoices", "DROP FUNCTION immutable_usage_invoice()",
            "DROP TABLE billing_usage_entries", "DROP FUNCTION immutable_usage_entry()",
            "ALTER TABLE organization_subscriptions DROP CONSTRAINT usage_authorization_pair, DROP COLUMN usage_authorization_id, DROP COLUMN usage_authorized_at, DROP COLUMN overage_enabled_at",
        ]
        for statement in statements { try await sql.raw(SQLQueryString(stringLiteral: statement)).run() }
    }
}
