import FluentKit
import SQLKit

/// Postgres가 직접 실행하는 감사 기록 수정·삭제도 거부한다.
public struct EnforceAuditEventImmutability: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        let statements: [SQLQueryString] = [
            """
            CREATE OR REPLACE FUNCTION registry_audit_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
            BEGIN
                IF TG_OP = 'UPDATE' THEN
                    -- 부모 삭제의 SET NULL만 허용하고 비정규화 귀속·내용은 보존한다.
                    IF pg_trigger_depth() > 1
                       AND (to_jsonb(NEW) - 'actor_user_id' - 'organization_id') = (to_jsonb(OLD) - 'actor_user_id' - 'organization_id')
                       AND (NEW.actor_user_id IS NOT DISTINCT FROM OLD.actor_user_id OR
                            (NEW.actor_user_id IS NULL AND NOT EXISTS (SELECT 1 FROM users WHERE id = OLD.actor_user_id)))
                       AND (NEW.organization_id IS NOT DISTINCT FROM OLD.organization_id OR
                            (NEW.organization_id IS NULL AND NOT EXISTS (SELECT 1 FROM organizations WHERE id = OLD.organization_id)))
                    THEN RETURN NEW;
                    END IF;
                END IF;
                RAISE EXCEPTION 'audit_events are append-only' USING ERRCODE = '42501';
            END;
            $$
            """,
            "CREATE OR REPLACE TRIGGER registry_audit_row_guard BEFORE UPDATE OR DELETE ON audit_events FOR EACH ROW EXECUTE FUNCTION registry_audit_append_only()",
            "CREATE OR REPLACE TRIGGER registry_audit_truncate_guard BEFORE TRUNCATE ON audit_events FOR EACH STATEMENT EXECUTE FUNCTION registry_audit_append_only()",
        ]
        for statement in statements { try await sql.raw(statement).run() }
    }

    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        try await sql.raw("DROP TRIGGER IF EXISTS registry_audit_truncate_guard ON audit_events").run()
        try await sql.raw("DROP TRIGGER IF EXISTS registry_audit_row_guard ON audit_events").run()
        try await sql.raw("DROP FUNCTION IF EXISTS registry_audit_append_only()").run()
    }
}
