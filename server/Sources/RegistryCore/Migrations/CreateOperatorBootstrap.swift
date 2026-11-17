import FluentKit
import SQLKit

public struct CreateOperatorBootstrap: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw Failure.sqlRequired }
            try await sql.raw("""
                ALTER TABLE operator_audit_events
                ADD COLUMN local_execution_evidence jsonb
                """).run()
            try await sql.raw("""
                CREATE TABLE operator_bootstrap_state (
                    id integer PRIMARY KEY CHECK (id = 1),
                    initialized_at timestamptz,
                    completed_at timestamptz,
                    relying_party_id text,
                    CHECK (completed_at IS NULL OR initialized_at IS NOT NULL)
                )
                """).run()
            // Existing operator authority must never be mistaken for a fresh installation.
            try await sql.raw("""
                INSERT INTO operator_bootstrap_state (id, initialized_at, completed_at, relying_party_id)
                SELECT 1,
                    CASE WHEN EXISTS (SELECT 1 FROM operator_accounts) THEN CURRENT_TIMESTAMP END,
                    CASE WHEN EXISTS (
                        SELECT 1 FROM operator_accounts a
                        JOIN operator_grants g ON g.operator_id = a.id
                        JOIN operator_passkeys k ON k.operator_id = a.id
                        WHERE a.state = 'active' AND a.email_verified_at IS NOT NULL
                          AND g.role = 'superadmin' AND g.revoked_at IS NULL
                    ) THEN CURRENT_TIMESTAMP END,
                    (SELECT k.relying_party_id FROM operator_accounts a
                     JOIN operator_grants g ON g.operator_id = a.id
                     JOIN operator_passkeys k ON k.operator_id = a.id
                     WHERE a.state = 'active' AND a.email_verified_at IS NOT NULL
                       AND g.role = 'superadmin' AND g.revoked_at IS NULL
                     ORDER BY k.id LIMIT 1)
                """).run()
            try await sql.raw("""
                CREATE TABLE operator_local_enrollments (
                    id uuid PRIMARY KEY,
                    invitation_id uuid NOT NULL UNIQUE REFERENCES operator_invitations(id),
                    kind text NOT NULL CHECK (kind IN ('bootstrap', 'recovery')),
                    relying_party_id text NOT NULL CHECK (octet_length(relying_party_id) BETWEEN 1 AND 253),
                    target_id uuid,
                    incident_id text NOT NULL CHECK (octet_length(incident_id) BETWEEN 1 AND 200),
                    reason text NOT NULL CHECK (octet_length(reason) BETWEEN 1 AND 1000),
                    authority text NOT NULL CHECK (octet_length(authority) BETWEEN 1 AND 1000),
                    generation integer NOT NULL CHECK (generation > 0),
                    created_at timestamptz NOT NULL,
                    completed_at timestamptz,
                    CHECK ((kind = 'recovery') = (target_id IS NOT NULL))
                )
                """).run()
            try await sql.raw("""
                CREATE UNIQUE INDEX operator_recovery_incident
                ON operator_local_enrollments (incident_id) WHERE kind = 'recovery'
                """).run()
            try await sql.raw("""
                CREATE FUNCTION operator_bootstrap_permanent() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    IF TG_OP <> 'UPDATE' THEN
                        RAISE EXCEPTION 'operator initialization cannot be removed' USING ERRCODE = '42501';
                    END IF;
                    IF NEW.id <> OLD.id
                       OR (OLD.initialized_at IS NOT NULL AND NEW.relying_party_id IS DISTINCT FROM OLD.relying_party_id)
                       OR (OLD.initialized_at IS NOT NULL AND NEW.initialized_at IS DISTINCT FROM OLD.initialized_at)
                       OR (OLD.completed_at IS NOT NULL AND NEW.completed_at IS DISTINCT FROM OLD.completed_at) THEN
                        RAISE EXCEPTION 'operator initialization cannot be reset' USING ERRCODE = '42501';
                    END IF;
                    RETURN NEW;
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_bootstrap_row_guard
                BEFORE UPDATE OR DELETE ON operator_bootstrap_state
                FOR EACH ROW EXECUTE FUNCTION operator_bootstrap_permanent()
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_bootstrap_truncate_guard
                BEFORE TRUNCATE ON operator_bootstrap_state
                FOR EACH STATEMENT EXECUTE FUNCTION operator_bootstrap_permanent()
                """).run()
            try await sql.raw("""
                CREATE FUNCTION operator_authority_lock() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    -- Force a serialization failure for conflicting writes on a stale transaction snapshot.
                    UPDATE operator_bootstrap_state SET id = id WHERE id = 1;
                    RETURN NULL;
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE FUNCTION operator_last_superadmin() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    IF EXISTS (SELECT 1 FROM operator_bootstrap_state WHERE completed_at IS NOT NULL)
                       AND NOT EXISTS (
                           SELECT 1 FROM operator_accounts a
                           JOIN operator_grants g ON g.operator_id = a.id
                           JOIN operator_passkeys k ON k.operator_id = a.id
                           JOIN operator_bootstrap_state s ON s.relying_party_id = k.relying_party_id
                           WHERE a.state = 'active' AND a.email_verified_at IS NOT NULL
                             AND g.role = 'superadmin' AND g.revoked_at IS NULL
                       ) THEN
                        RAISE EXCEPTION 'last active superadmin must be preserved' USING ERRCODE = '42501';
                    END IF;
                    RETURN NULL;
                END;
                $$
                """).run()
            for (table, columns) in [
                ("operator_accounts", "id, state, email_verified_at"),
                ("operator_grants", "operator_id, role, revoked_at"),
                ("operator_passkeys", "operator_id, relying_party_id, credential_id, public_key"),
            ] {
                try await sql.raw(SQLQueryString(stringLiteral: """
                    CREATE TRIGGER \(table)_authority_lock BEFORE INSERT OR DELETE OR TRUNCATE OR UPDATE OF \(columns) ON \(table)
                    FOR EACH STATEMENT EXECUTE FUNCTION operator_authority_lock()
                    """)).run()
                try await sql.raw(SQLQueryString(stringLiteral: """
                    CREATE TRIGGER \(table)_last_superadmin AFTER DELETE OR TRUNCATE OR UPDATE OF \(columns) ON \(table)
                    FOR EACH STATEMENT EXECUTE FUNCTION operator_last_superadmin()
                    """)).run()
            }
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw Failure.sqlRequired }
            let rows = try await sql.raw("SELECT id FROM operator_bootstrap_state WHERE initialized_at IS NOT NULL FOR UPDATE").all()
            guard rows.isEmpty else { throw Failure.initializationMustBePreserved }
            for table in ["operator_accounts", "operator_grants", "operator_passkeys"] {
                try await sql.raw(SQLQueryString(stringLiteral: "DROP TRIGGER \(table)_authority_lock ON \(table)")).run()
                try await sql.raw(SQLQueryString(stringLiteral: "DROP TRIGGER \(table)_last_superadmin ON \(table)")).run()
            }
            try await sql.raw("DROP FUNCTION operator_authority_lock()").run()
            try await sql.raw("DROP FUNCTION operator_last_superadmin()").run()
            try await sql.raw("DROP TABLE operator_local_enrollments").run()
            try await sql.raw("DROP TABLE operator_bootstrap_state").run()
            try await sql.raw("DROP FUNCTION operator_bootstrap_permanent()").run()
            try await sql.raw("ALTER TABLE operator_audit_events DROP COLUMN local_execution_evidence").run()
        }
    }

    private enum Failure: Error { case sqlRequired, initializationMustBePreserved }
}
