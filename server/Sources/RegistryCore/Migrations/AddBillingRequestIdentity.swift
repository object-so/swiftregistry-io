import FluentKit
import Foundation
import SQLKit

public struct AddBillingRequestIdentity: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let statements = [
            "ALTER TABLE organization_subscriptions ADD COLUMN billing_merchant_id TEXT, ADD COLUMN billing_credential_id TEXT",
            """
            ALTER TABLE billing_payment_attempts
              ADD COLUMN amount_won BIGINT NOT NULL DEFAULT 9900 CHECK (amount_won > 0),
              ADD COLUMN environment TEXT CHECK (environment IN ('test','live')),
              ADD COLUMN request_json TEXT, ADD COLUMN provider_receipt TEXT,
              ADD COLUMN lease_token UUID, ADD COLUMN lease_until TIMESTAMPTZ,
              ADD COLUMN last_lookup_at TIMESTAMPTZ, ADD COLUMN last_charge_at TIMESTAMPTZ,
              ADD COLUMN reconciliation_pending BOOLEAN NOT NULL DEFAULT true
            """,
            """
            UPDATE billing_payment_attempts p SET environment = s.environment
              FROM organization_subscriptions s WHERE s.organization_id = p.organization_id
            """,
            "UPDATE billing_payment_attempts SET reconciliation_pending = NOT completed",
            """
            DO $$ DECLARE constraint_name TEXT; BEGIN
              FOR constraint_name IN SELECT c.conname FROM pg_constraint c
                WHERE c.conrelid = 'billing_payment_attempts'::regclass AND c.contype = 'f'
                  AND c.confrelid = 'organizations'::regclass
              LOOP EXECUTE format('ALTER TABLE billing_payment_attempts DROP CONSTRAINT %I', constraint_name); END LOOP;
            END $$
            """,
            """
            CREATE INDEX billing_payment_reconcile_due ON billing_payment_attempts
              (environment, last_lookup_at NULLS FIRST, id) WHERE reconciliation_pending = true
            """,
            """
            CREATE FUNCTION immutable_billing_request() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
              IF OLD.request_json IS NOT NULL AND
                (NEW.request_json IS DISTINCT FROM OLD.request_json OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
                 OR NEW.order_id IS DISTINCT FROM OLD.order_id OR NEW.amount_won IS DISTINCT FROM OLD.amount_won
                 OR NEW.environment IS DISTINCT FROM OLD.environment OR NEW.period_start IS DISTINCT FROM OLD.period_start
                 OR NEW.period_end IS DISTINCT FROM OLD.period_end) THEN
                RAISE EXCEPTION 'immutable billing request';
              END IF;
              RETURN NEW;
            END $$
            """,
            """
            CREATE TRIGGER immutable_billing_request BEFORE UPDATE ON billing_payment_attempts
              FOR EACH ROW EXECUTE FUNCTION immutable_billing_request()
            """,
        ]
        for statement in statements { try await sql.raw(SQLQueryString(stringLiteral: statement)).run() }
    }
    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let statements = [
            "DROP TRIGGER immutable_billing_request ON billing_payment_attempts",
            "DROP FUNCTION immutable_billing_request()",
            "DROP INDEX billing_payment_reconcile_due",
            """
            ALTER TABLE billing_payment_attempts DROP COLUMN amount_won, DROP COLUMN environment,
              DROP COLUMN request_json, DROP COLUMN provider_receipt, DROP COLUMN lease_token,
              DROP COLUMN lease_until, DROP COLUMN last_lookup_at, DROP COLUMN last_charge_at, DROP COLUMN reconciliation_pending
            """,
            """
            ALTER TABLE billing_payment_attempts ADD CONSTRAINT billing_payment_attempts_org_fk
              FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE NOT VALID
            """,
            "ALTER TABLE organization_subscriptions DROP COLUMN billing_merchant_id, DROP COLUMN billing_credential_id",
        ]
        for statement in statements { try await sql.raw(SQLQueryString(stringLiteral: statement)).run() }
    }
}
