import FluentKit
import SQLKit

/// #560. Appended after all existing migrations; rollback only removes the new queue.
public struct CreatePublishJob: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("""
            CREATE TABLE publish_jobs (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
                actor_id uuid NULL, scope text NOT NULL, name text NOT NULL, version text NOT NULL,
                state text NOT NULL CHECK (state IN ('queued','processing','succeeded','failed','canceled')),
                input_json text NOT NULL, problem_json text NULL, release_url text NOT NULL,
                staging_key text NULL, attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
                lease uuid NULL, available_at timestamptz NOT NULL, ready boolean NOT NULL DEFAULT false,
                created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL, expires_at timestamptz NOT NULL
            )
            """).run()
        try await sql.raw("CREATE UNIQUE INDEX publish_jobs_active_version ON publish_jobs(scope, name, version) WHERE state IN ('queued','processing')").run()
        try await sql.raw("CREATE INDEX publish_jobs_selection ON publish_jobs(state, updated_at)").run()
        try await sql.raw("CREATE INDEX publish_jobs_org_active ON publish_jobs(organization_id) WHERE state IN ('queued','processing')").run()
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(PublishJob.schema).delete()
    }
}
