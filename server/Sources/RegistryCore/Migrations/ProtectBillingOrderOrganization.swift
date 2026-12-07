import FluentKit
import SQLKit

public struct ProtectBillingOrderOrganization: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            try await sql.raw("""
                CREATE FUNCTION reject_billing_order_organization_change() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'immutable billing order organization';
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER immutable_billing_order_organization
                BEFORE UPDATE OF organization_id ON billing_payment_attempts
                FOR EACH ROW WHEN (OLD.organization_id IS DISTINCT FROM NEW.organization_id)
                EXECUTE FUNCTION reject_billing_order_organization_change()
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            try await sql.raw("DROP TRIGGER immutable_billing_order_organization ON billing_payment_attempts").run()
            try await sql.raw("DROP FUNCTION reject_billing_order_organization_change()").run()
        }
    }
}
