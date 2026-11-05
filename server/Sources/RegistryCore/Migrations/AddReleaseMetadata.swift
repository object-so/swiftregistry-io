import FluentKit
import SQLKit

/// #556: 기존 릴리스는 NULL. JSONB와 응답·서명용 원문을 같은 트랜잭션에서 저장한다.
public struct AddReleaseMetadata: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("""
            ALTER TABLE releases ADD COLUMN metadata jsonb NULL,
                ADD COLUMN metadata_raw text NULL,
                ADD CONSTRAINT release_metadata_object CHECK (
                    (metadata IS NULL AND metadata_raw IS NULL) OR
                    (metadata IS NOT NULL AND metadata_raw IS NOT NULL
                        AND jsonb_typeof(metadata) = 'object' AND metadata = metadata_raw::jsonb)
                )
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Release.schema)
            .deleteField("metadata").deleteField("metadata_raw").update()
    }
}
