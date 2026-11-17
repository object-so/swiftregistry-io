import FluentKit
import SQLKit

public struct CreateOperatorAccounts: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw MigrationError.sqlRequired }
            try await sql.raw("""
                CREATE TABLE operator_accounts (
                    id uuid PRIMARY KEY,
                    email text NOT NULL UNIQUE,
                    name text NOT NULL,
                    state text NOT NULL DEFAULT 'pending',
                    email_verified_at timestamptz,
                    created_at timestamptz,
                    updated_at timestamptz,
                    CONSTRAINT operator_email_valid CHECK (
                        email = lower(btrim(email)) AND char_length(email) BETWEEN 3 AND 254 AND right(email, 1) <> '.'
                        AND email !~ '[[:space:][:cntrl:]]'
                        AND email ~ '^[^@]+@[^@.][^@]*[.][^@]+$'
                    ),
                    CONSTRAINT operator_name_valid CHECK (
                        char_length(name) BETWEEN 1 AND 100 AND name = btrim(name)
                        AND name !~ '[[:cntrl:]]'
                    ),
                    CONSTRAINT operator_state_valid CHECK (state IN ('pending', 'active', 'suspended')),
                    CONSTRAINT operator_active_verified CHECK (state <> 'active' OR email_verified_at IS NOT NULL)
                )
                """).run()
            try await sql.raw("""
                CREATE TABLE operator_grants (
                    id uuid PRIMARY KEY,
                    operator_id uuid NOT NULL REFERENCES operator_accounts(id) ON DELETE CASCADE,
                    role text NOT NULL,
                    created_at timestamptz NOT NULL,
                    revoked_at timestamptz,
                    CONSTRAINT operator_grant_role CHECK (
                        role IN ('superadmin', 'operator', 'security', 'auditor', 'billing', 'support')
                    ),
                    CONSTRAINT operator_grant_unique UNIQUE (operator_id, role)
                )
                """).run()
            try await sql.raw("""
                CREATE TABLE operator_passkeys (
                    id uuid PRIMARY KEY,
                    operator_id uuid NOT NULL REFERENCES operator_accounts(id) ON DELETE CASCADE,
                    credential_id text NOT NULL UNIQUE,
                    relying_party_id text NOT NULL,
                    public_key bytea NOT NULL,
                    sign_count bigint NOT NULL CHECK (sign_count BETWEEN 0 AND 4294967295),
                    name text NOT NULL,
                    created_at timestamptz NOT NULL,
                    last_used_at timestamptz,
                    CONSTRAINT operator_key_identity CHECK (
                        credential_id <> '' AND relying_party_id <> '' AND octet_length(public_key) > 0
                    ),
                    CONSTRAINT operator_key_name CHECK (
                        char_length(name) BETWEEN 1 AND 100 AND name = btrim(name)
                        AND name !~ '[[:cntrl:]]'
                    )
                )
                """).run()
            try await sql.raw("CREATE INDEX operator_passkey_account ON operator_passkeys (operator_id)").run()
            try await sql.raw("""
                CREATE TABLE operator_sessions (
                    id uuid PRIMARY KEY,
                    operator_id uuid NOT NULL REFERENCES operator_accounts(id) ON DELETE CASCADE,
                    token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
                    authenticated_at timestamptz NOT NULL,
                    expires_at timestamptz NOT NULL,
                    idle_expires_at timestamptz NOT NULL,
                    revoked_at timestamptz,
                    created_at timestamptz,
                    CONSTRAINT operator_session_deadlines CHECK (
                        authenticated_at < idle_expires_at AND idle_expires_at <= expires_at
                    )
                )
                """).run()
            try await sql.raw("CREATE INDEX operator_session_account ON operator_sessions (operator_id)").run()
            try await sql.raw("""
                CREATE TABLE operator_invitations (
                    id uuid PRIMARY KEY,
                    email text NOT NULL,
                    role text NOT NULL CHECK (
                        role IN ('superadmin', 'operator', 'security', 'auditor', 'billing', 'support')
                    ),
                    token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
                    issued_by uuid REFERENCES operator_accounts(id),
                    expires_at timestamptz NOT NULL,
                    delivery_confirmed_at timestamptz,
                    accepted_at timestamptz,
                    cancelled_at timestamptz,
                    created_at timestamptz NOT NULL,
                    CONSTRAINT operator_invite_email CHECK (
                        email = lower(btrim(email)) AND char_length(email) BETWEEN 3 AND 254 AND right(email, 1) <> '.'
                        AND email !~ '[[:space:][:cntrl:]]'
                        AND email ~ '^[^@]+@[^@.][^@]*[.][^@]+$'
                    ),
                    CONSTRAINT operator_invite_deadline CHECK (expires_at > created_at),
                    CONSTRAINT operator_invite_delivery CHECK (delivery_confirmed_at IS NULL OR
                        (delivery_confirmed_at >= created_at AND delivery_confirmed_at < expires_at)),
                    CONSTRAINT operator_invite_terminal CHECK (accepted_at IS NULL OR cancelled_at IS NULL)
                )
                """).run()
            try await sql.raw("CREATE INDEX operator_invite_email ON operator_invitations (email)").run()
            try await sql.raw("""
                CREATE TABLE operator_challenges (
                    id uuid PRIMARY KEY,
                    operator_id uuid REFERENCES operator_accounts(id) ON DELETE CASCADE,
                    purpose text NOT NULL CHECK (purpose IN ('login', 'enrollment', 'reauthentication')),
                    token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
                    binding_hash text NOT NULL CHECK (binding_hash ~ '^[0-9a-f]{64}$'),
                    context bytea NOT NULL CHECK (octet_length(context) > 0),
                    expires_at timestamptz NOT NULL,
                    created_at timestamptz NOT NULL,
                    CONSTRAINT operator_challenge_deadline CHECK (expires_at > created_at)
                )
                """).run()
            try await sql.raw("CREATE INDEX operator_challenge_account ON operator_challenges (operator_id)").run()
            try await sql.raw("""
                CREATE TABLE operator_audit_events (
                    id uuid PRIMARY KEY,
                    actor_id uuid,
                    subject_id uuid,
                    action text NOT NULL CHECK (action ~ '^operator[.][a-z][a-z0-9.-]{0,99}$'),
                    outcome text NOT NULL CHECK (outcome IN ('success', 'denied')),
                    created_at timestamptz NOT NULL
                )
                """).run()
            try await sql.raw("CREATE INDEX operator_audit_created ON operator_audit_events (created_at, id)").run()
            try await sql.raw("""
                CREATE FUNCTION operator_audit_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
                BEGIN
                    RAISE EXCEPTION 'operator audit events are append-only' USING ERRCODE = '42501';
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_audit_row_guard BEFORE UPDATE OR DELETE ON operator_audit_events
                FOR EACH ROW EXECUTE FUNCTION operator_audit_append_only()
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_audit_truncate_guard BEFORE TRUNCATE ON operator_audit_events
                FOR EACH STATEMENT EXECUTE FUNCTION operator_audit_append_only()
                """).run()
            // Keep revocation atomic with authority changes, including future administrative writers.
            try await sql.raw("""
                CREATE FUNCTION operator_invalidate_auth() RETURNS trigger LANGUAGE plpgsql AS $$
                DECLARE
                    affected uuid;
                    targets uuid[] := ARRAY[]::uuid[];
                    revoked integer;
                    discarded integer;
                BEGIN
                    IF TG_OP <> 'INSERT' THEN
                        targets := array_append(targets, (to_jsonb(OLD) ->> TG_ARGV[0])::uuid);
                    END IF;
                    IF TG_OP <> 'DELETE' THEN
                        targets := array_append(targets, (to_jsonb(NEW) ->> TG_ARGV[0])::uuid);
                    END IF;
                    FOREACH affected IN ARRAY targets LOOP
                        UPDATE operator_sessions SET revoked_at = clock_timestamp()
                            WHERE operator_id = affected AND revoked_at IS NULL;
                        GET DIAGNOSTICS revoked = ROW_COUNT;
                        DELETE FROM operator_challenges WHERE operator_id = affected;
                        GET DIAGNOSTICS discarded = ROW_COUNT;
                        IF revoked + discarded > 0 THEN
                            INSERT INTO operator_audit_events (id, subject_id, action, outcome, created_at)
                                VALUES (gen_random_uuid(), affected, 'operator.sessions.revoked', 'success', clock_timestamp());
                        END IF;
                    END LOOP;
                    RETURN NULL;
                END;
                $$
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_account_auth_change AFTER UPDATE ON operator_accounts FOR EACH ROW
                WHEN ((OLD.email, OLD.state, OLD.email_verified_at) IS DISTINCT FROM (NEW.email, NEW.state, NEW.email_verified_at))
                EXECUTE FUNCTION operator_invalidate_auth('id')
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_grant_auth_change AFTER UPDATE ON operator_grants FOR EACH ROW
                WHEN ((OLD.operator_id, OLD.role, OLD.revoked_at) IS DISTINCT FROM (NEW.operator_id, NEW.role, NEW.revoked_at))
                EXECUTE FUNCTION operator_invalidate_auth('operator_id')
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_grant_auth_membership AFTER INSERT OR DELETE ON operator_grants
                FOR EACH ROW EXECUTE FUNCTION operator_invalidate_auth('operator_id')
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_key_auth_change AFTER UPDATE ON operator_passkeys FOR EACH ROW
                WHEN ((OLD.operator_id, OLD.credential_id, OLD.relying_party_id, OLD.public_key)
                    IS DISTINCT FROM (NEW.operator_id, NEW.credential_id, NEW.relying_party_id, NEW.public_key))
                EXECUTE FUNCTION operator_invalidate_auth('operator_id')
                """).run()
            try await sql.raw("""
                CREATE TRIGGER operator_key_auth_membership AFTER INSERT OR DELETE ON operator_passkeys
                FOR EACH ROW EXECUTE FUNCTION operator_invalidate_auth('operator_id')
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.transaction { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw MigrationError.sqlRequired }
            try await sql.raw("DROP TRIGGER operator_account_auth_change ON operator_accounts").run()
            try await sql.raw("DROP TRIGGER operator_grant_auth_change ON operator_grants").run()
            try await sql.raw("DROP TRIGGER operator_grant_auth_membership ON operator_grants").run()
            try await sql.raw("DROP TRIGGER operator_key_auth_change ON operator_passkeys").run()
            try await sql.raw("DROP TRIGGER operator_key_auth_membership ON operator_passkeys").run()
            try await sql.raw("DROP FUNCTION operator_invalidate_auth()").run()
            try await sql.raw("DROP TABLE operator_audit_events").run()
            try await sql.raw("DROP FUNCTION operator_audit_append_only()").run()
            try await sql.raw("DROP TABLE operator_challenges").run()
            try await sql.raw("DROP TABLE operator_invitations").run()
            try await sql.raw("DROP TABLE operator_sessions").run()
            try await sql.raw("DROP TABLE operator_passkeys").run()
            try await sql.raw("DROP TABLE operator_grants").run()
            try await sql.raw("DROP TABLE operator_accounts").run()
        }
    }

    private enum MigrationError: Error { case sqlRequired }
}
