import Foundation
import FluentKit
import SQLKit

/// Append-only migration: persisted resolved documents are separate from immutable Swift manifests.
public struct CreateObservation: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        let statements = """
            CREATE TABLE release_dependency_documents (
                id uuid PRIMARY KEY, release_id uuid NOT NULL UNIQUE REFERENCES releases(id) ON DELETE CASCADE,
                content text NOT NULL CHECK (octet_length(content) <= 1048576));
            CREATE TABLE release_scan_statuses (
                id uuid PRIMARY KEY, release_id uuid NOT NULL UNIQUE REFERENCES releases(id) ON DELETE CASCADE,
                status text NOT NULL, fetched_at timestamptz NOT NULL);
            CREATE TABLE vulnerability_findings (
                id uuid PRIMARY KEY, release_id uuid NOT NULL REFERENCES releases(id) ON DELETE CASCADE,
                osv_id text NOT NULL, summary text NOT NULL, severity text NOT NULL, fetched_at timestamptz NOT NULL,
                UNIQUE(release_id, osv_id));
            CREATE TABLE organization_webhooks (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                url text NOT NULL CHECK (url LIKE 'https://%'), encrypted_secret bytea NOT NULL,
                events text[] NOT NULL, enabled boolean NOT NULL, failure_count integer NOT NULL DEFAULT 0 CHECK (failure_count >= 0));
            CREATE TABLE webhook_deliveries (
                id uuid PRIMARY KEY, webhook_id uuid NOT NULL REFERENCES organization_webhooks(id) ON DELETE CASCADE,
                event text NOT NULL, payload text NOT NULL, status text NOT NULL CHECK (status IN ('pending','delivered','failed')),
                attempts integer NOT NULL CHECK (attempts BETWEEN 0 AND 6), next_attempt_at timestamptz NOT NULL, response_code integer);
            CREATE INDEX webhook_deliveries_due ON webhook_deliveries(next_attempt_at) WHERE status = 'pending';
            CREATE TABLE notification_preferences (
                id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                event text NOT NULL, email boolean NOT NULL, UNIQUE(user_id, organization_id, event));
            CREATE TABLE notification_events (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                event text NOT NULL, dedup_key text NOT NULL, payload text NOT NULL, created_at timestamptz NOT NULL,
                UNIQUE(organization_id, event, dedup_key));
            CREATE TABLE notification_email_deliveries (
                id uuid PRIMARY KEY, event_id uuid NOT NULL REFERENCES notification_events(id) ON DELETE CASCADE,
                user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                status text NOT NULL CHECK (status IN ('pending','delivered','failed','suppressed')),
                attempts integer NOT NULL CHECK (attempts BETWEEN 0 AND 6), next_attempt_at timestamptz NOT NULL,
                UNIQUE(event_id, user_id));
            """
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            for statement in statements.split(separator: ";") where !statement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try await sql.raw(SQLQueryString(stringLiteral: String(statement))).run()
            }
        }
    }
    public func revert(on database: any Database) async throws {
        for schema in ["notification_email_deliveries", "notification_events", "notification_preferences", "webhook_deliveries",
                       "organization_webhooks", "vulnerability_findings", "release_scan_statuses", "release_dependency_documents"] {
            try await database.schema(schema).delete()
        }
    }
}

public struct AddMirrorAdminScope: AsyncMigration {
    public init() {}
    private func replace(on database: any Database, mirror: Bool) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let values = "read|write|admin|package:read|package:publish|package:admin|org:read|org:admin" + (mirror ? "|mirror:admin" : "")
        let expression = "^(|(" + values + ")(,(" + values + "))*)$"
        let statement = "ALTER TABLE tokens DROP CONSTRAINT token_scopes_known, " +
            "ADD CONSTRAINT token_scopes_known CHECK (scopes ~ '" + expression + "')"
        try await sql.raw(SQLQueryString(stringLiteral: statement)).run()
    }
    public func prepare(on database: any Database) async throws { try await replace(on: database, mirror: true) }
    // Refuse downgrade while mirror tokens exist rather than silently dropping their authority.
    public func revert(on database: any Database) async throws { try await replace(on: database, mirror: false) }
}
