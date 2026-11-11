import FluentKit
import SQLKit

public struct CreateTeams: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw MigrationError.sqlRequired }
            try await sql.raw("ALTER TABLE memberships ADD CONSTRAINT membership_tenant_key UNIQUE (id, organization_id)").run()
            try await sql.raw("""
                CREATE TABLE teams (
                    id uuid PRIMARY KEY,
                    organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                    name text NOT NULL,
                    created_at timestamptz,
                    CONSTRAINT team_name_valid CHECK (
                        char_length(name) BETWEEN 1 AND 100 AND name = btrim(name) AND name !~ '[[:cntrl:]]'
                    ),
                    CONSTRAINT team_name_unique UNIQUE (organization_id, name),
                    CONSTRAINT team_tenant_key UNIQUE (id, organization_id)
                )
                """).run()
            try await sql.raw("""
                CREATE TABLE team_memberships (
                    id uuid PRIMARY KEY,
                    organization_id uuid NOT NULL,
                    team_id uuid NOT NULL,
                    membership_id uuid NOT NULL,
                    created_at timestamptz,
                    CONSTRAINT team_membership_team FOREIGN KEY (team_id, organization_id)
                        REFERENCES teams(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT team_membership_member FOREIGN KEY (membership_id, organization_id)
                        REFERENCES memberships(id, organization_id) ON DELETE CASCADE,
                    CONSTRAINT team_membership_unique UNIQUE (team_id, membership_id)
                )
                """).run()
            try await sql.raw("CREATE INDEX team_membership_member_index ON team_memberships (membership_id, organization_id)").run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw MigrationError.sqlRequired }
            try await sql.raw("DROP TABLE team_memberships").run()
            try await sql.raw("DROP TABLE teams").run()
            try await sql.raw("ALTER TABLE memberships DROP CONSTRAINT membership_tenant_key").run()
        }
    }

    private enum MigrationError: Error { case sqlRequired }
}
