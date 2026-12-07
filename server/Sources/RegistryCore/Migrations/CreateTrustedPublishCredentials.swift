import FluentKit
import SQLKit

public struct CreateTrustedPublishCredentials: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            try await sql.raw("""
                CREATE TABLE trusted_publisher_registrations (
                    id UUID PRIMARY KEY,
                    organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                    package_id UUID NOT NULL REFERENCES packages(id) ON DELETE CASCADE,
                    policy_json TEXT NOT NULL,
                    epoch UUID NOT NULL DEFAULT gen_random_uuid(),
                    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    disabled_at TIMESTAMPTZ,
                    revoked_at TIMESTAMPTZ
                )
                """).run()
            try await sql.raw("""
                CREATE FUNCTION renew_trusted_publisher_epoch() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    NEW.epoch := gen_random_uuid();
                    RETURN NEW;
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER renew_trusted_publisher_epoch
                BEFORE UPDATE ON trusted_publisher_registrations
                FOR EACH ROW EXECUTE FUNCTION renew_trusted_publisher_epoch()
                """).run()
            try await sql.raw("""
                CREATE TABLE trusted_publish_credentials (
                    id UUID PRIMARY KEY,
                    registration_id UUID NOT NULL REFERENCES trusted_publisher_registrations(id) ON DELETE CASCADE,
                    organization_id UUID NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                    package_id UUID NOT NULL REFERENCES packages(id) ON DELETE CASCADE,
                    registration_epoch UUID NOT NULL,
                    scope TEXT NOT NULL,
                    name TEXT NOT NULL,
                    version TEXT NOT NULL,
                    token_hash TEXT NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
                    expires_at TIMESTAMPTZ NOT NULL
                )
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { tx in
            try await tx.schema("trusted_publish_credentials").delete()
            try await tx.schema("trusted_publisher_registrations").delete()
            guard let sql = tx as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
            try await sql.raw("DROP FUNCTION renew_trusted_publisher_epoch()").run()
        }
    }
}
