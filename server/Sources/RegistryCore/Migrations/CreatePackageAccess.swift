import FluentKit
import SQLKit

public struct CreatePackageAccess: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw PackageAccessMigrationError.sqlRequired }
            // Old accepted jobs may target packages that do not exist in the access snapshot yet.
            try await sql.raw("SELECT pg_advisory_xact_lock(hashtext('publish-queue'))").run()
            guard try await PublishJob.query(on: tx).filter(\.$state ~~ ["queued", "processing"]).first() == nil else {
                throw PackageAccessMigrationError.activePublishJobs
            }
            try await sql.raw("ALTER TABLE scopes ADD CONSTRAINT scope_tenant_key UNIQUE (id, organization_id)").run()
            try await sql.raw("ALTER TABLE packages ADD CONSTRAINT package_scope_key UNIQUE (id, scope_id)").run()
            try await sql.raw("ALTER TABLE tokens ADD CONSTRAINT token_tenant_key UNIQUE (id, organization_id)").run()
            try await sql.raw("""
                CREATE TABLE service_accounts (
                    id uuid PRIMARY KEY,
                    organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                    name text NOT NULL,
                    created_by uuid REFERENCES users(id) ON DELETE SET NULL,
                    created_at timestamptz NOT NULL DEFAULT now(),
                    disabled_at timestamptz,
                    CONSTRAINT service_account_name_valid CHECK (
                        char_length(name) BETWEEN 1 AND 100 AND name = btrim(name) AND name !~ '[[:cntrl:]]'
                    ),
                    CONSTRAINT service_account_tenant_key UNIQUE (id, organization_id)
                )
                """).run()
            try await sql.raw("CREATE UNIQUE INDEX service_account_active_name ON service_accounts (organization_id, name) WHERE disabled_at IS NULL").run()
            try await sql.raw("""
                CREATE TABLE service_account_credentials (
                    id uuid PRIMARY KEY,
                    organization_id uuid NOT NULL,
                    service_account_id uuid NOT NULL,
                    issued_by uuid REFERENCES users(id) ON DELETE SET NULL,
                    token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
                    scopes text NOT NULL CHECK (scopes ~ '^(package:read|package:publish|package:admin)(,(package:read|package:publish|package:admin))*$'),
                    created_at timestamptz NOT NULL,
                    expires_at timestamptz NOT NULL,
                    revoked_at timestamptz,
                    last_used_at timestamptz,
                    last_used_ip text,
                    CONSTRAINT service_credential_account FOREIGN KEY (service_account_id, organization_id)
                        REFERENCES service_accounts(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT service_credential_tenant_key UNIQUE (id, organization_id),
                    CONSTRAINT service_credential_lifetime CHECK (
                        isfinite(created_at) AND isfinite(expires_at) AND expires_at > created_at
                        AND EXTRACT(EPOCH FROM (expires_at - created_at)) <= 7776000
                    )
                )
                """).run()
            try await sql.raw("CREATE INDEX service_credential_account_index ON service_account_credentials (service_account_id, organization_id)").run()
            try await sql.raw("""
                CREATE TABLE package_grants (
                    id uuid PRIMARY KEY,
                    organization_id uuid NOT NULL,
                    scope_id uuid NOT NULL,
                    package_id uuid NOT NULL,
                    membership_id uuid,
                    team_id uuid,
                    service_account_id uuid,
                    permission text NOT NULL CHECK (permission IN ('read', 'publish', 'admin')),
                    created_at timestamptz NOT NULL DEFAULT now(),
                    CONSTRAINT package_grant_subject CHECK (num_nonnulls(membership_id, team_id, service_account_id) = 1),
                    CONSTRAINT package_grant_package FOREIGN KEY (package_id, scope_id)
                        REFERENCES packages(id, scope_id) ON DELETE CASCADE,
                    CONSTRAINT package_grant_scope FOREIGN KEY (scope_id, organization_id)
                        REFERENCES scopes(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT package_grant_member FOREIGN KEY (membership_id, organization_id)
                        REFERENCES memberships(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT package_grant_team FOREIGN KEY (team_id, organization_id)
                        REFERENCES teams(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT package_grant_service FOREIGN KEY (service_account_id, organization_id)
                        REFERENCES service_accounts(id, organization_id) ON DELETE CASCADE
                )
                """).run()
            try await sql.raw("CREATE UNIQUE INDEX package_grant_member_unique ON package_grants (package_id, membership_id) WHERE membership_id IS NOT NULL").run()
            try await sql.raw("CREATE UNIQUE INDEX package_grant_team_unique ON package_grants (package_id, team_id) WHERE team_id IS NOT NULL").run()
            try await sql.raw("CREATE UNIQUE INDEX package_grant_service_unique ON package_grants (package_id, service_account_id) WHERE service_account_id IS NOT NULL").run()
            try await sql.raw("CREATE INDEX package_grant_member_index ON package_grants (membership_id, organization_id)").run()
            try await sql.raw("CREATE INDEX package_grant_team_index ON package_grants (team_id, organization_id)").run()
            try await sql.raw("CREATE INDEX package_grant_service_index ON package_grants (service_account_id, organization_id)").run()
            try await sql.raw("""
                CREATE TABLE token_package_access (
                    id uuid PRIMARY KEY,
                    organization_id uuid NOT NULL,
                    scope_id uuid NOT NULL,
                    package_id uuid NOT NULL,
                    token_id uuid NOT NULL,
                    permission text NOT NULL CHECK (permission IN ('read', 'publish', 'admin')),
                    CONSTRAINT token_package_unique UNIQUE (token_id, package_id),
                    CONSTRAINT token_package_token FOREIGN KEY (token_id, organization_id)
                        REFERENCES tokens(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT token_package_package FOREIGN KEY (package_id, scope_id)
                        REFERENCES packages(id, scope_id) ON DELETE CASCADE,
                    CONSTRAINT token_package_scope FOREIGN KEY (scope_id, organization_id)
                        REFERENCES scopes(id, organization_id) ON DELETE CASCADE
                )
                """).run()
            try await sql.raw("""
                CREATE TABLE service_credential_package_access (
                    id uuid PRIMARY KEY,
                    organization_id uuid NOT NULL,
                    scope_id uuid NOT NULL,
                    package_id uuid NOT NULL,
                    credential_id uuid NOT NULL,
                    permission text NOT NULL CHECK (permission IN ('read', 'publish', 'admin')),
                    CONSTRAINT service_credential_package_unique UNIQUE (credential_id, package_id),
                    CONSTRAINT service_credential_package_credential FOREIGN KEY (credential_id, organization_id)
                        REFERENCES service_account_credentials(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT service_credential_package_package FOREIGN KEY (package_id, scope_id)
                        REFERENCES packages(id, scope_id) ON DELETE CASCADE,
                    CONSTRAINT service_credential_package_scope FOREIGN KEY (scope_id, organization_id)
                        REFERENCES scopes(id, organization_id) ON DELETE CASCADE
                )
                """).run()
            // Snapshot existing relations only; new members, packages and tokens get no wildcard access.
            try await sql.raw("""
                INSERT INTO package_grants (id, organization_id, scope_id, package_id, membership_id, permission)
                SELECT gen_random_uuid(), m.organization_id, s.id, p.id, m.id, 'publish'
                FROM memberships m JOIN scopes s ON s.organization_id = m.organization_id
                JOIN packages p ON p.scope_id = s.id
                """).run()
            try await sql.raw("""
                WITH levels AS (
                    SELECT t.id, t.organization_id, t.user_id, m.role,
                        CASE
                            WHEN string_to_array(t.scopes, ',') && ARRAY['admin', 'package:admin']::text[] THEN 'admin'
                            WHEN string_to_array(t.scopes, ',') && ARRAY['write', 'package:publish']::text[] THEN 'publish'
                            WHEN string_to_array(t.scopes, ',') && ARRAY['read', 'package:read']::text[] THEN 'read'
                            ELSE NULL
                        END AS permission
                    FROM tokens t LEFT JOIN memberships m
                        ON m.user_id = t.user_id AND m.organization_id = t.organization_id
                    WHERE t.organization_id IS NOT NULL AND (t.user_id IS NULL OR m.id IS NOT NULL)
                )
                INSERT INTO token_package_access (id, organization_id, scope_id, package_id, token_id, permission)
                SELECT gen_random_uuid(), t.organization_id, s.id, p.id, t.id,
                    CASE WHEN t.user_id IS NOT NULL AND t.role = 'member' AND t.permission = 'admin'
                        THEN 'publish' ELSE t.permission END
                FROM levels t JOIN scopes s ON s.organization_id = t.organization_id
                JOIN packages p ON p.scope_id = s.id WHERE t.permission IS NOT NULL
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw PackageAccessMigrationError.sqlRequired }
            for table in [ServiceCredentialPackageAccess.schema, TokenPackageAccess.schema, PackageGrant.schema,
                          ServiceAccountCredential.schema, ServiceAccount.schema] {
                try await tx.schema(table).delete()
            }
            try await sql.raw("ALTER TABLE tokens DROP CONSTRAINT token_tenant_key").run()
            try await sql.raw("ALTER TABLE packages DROP CONSTRAINT package_scope_key").run()
            try await sql.raw("ALTER TABLE scopes DROP CONSTRAINT scope_tenant_key").run()
        }
    }

}

public enum PackageAccessMigrationError: Error, Equatable, Sendable { case sqlRequired, activePublishJobs }
