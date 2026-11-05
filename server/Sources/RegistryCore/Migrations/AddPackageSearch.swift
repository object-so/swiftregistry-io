import FluentKit
import SQLKit

/// #558. Extension installation requires a deployment role allowed to install pg_trgm.
public struct AddPackageSearch: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("CREATE EXTENSION IF NOT EXISTS pg_trgm").run()
        try await sql.raw("CREATE INDEX IF NOT EXISTS packages_search_name_trgm ON packages USING gin (name gin_trgm_ops)").run()
        try await sql.raw("CREATE INDEX IF NOT EXISTS scopes_search_name_trgm ON scopes USING gin (name gin_trgm_ops)").run()
        try await sql.raw("CREATE INDEX IF NOT EXISTS releases_search_description_trgm ON releases USING gin ((COALESCE(metadata->>'description', '')) gin_trgm_ops)").run()
        try await sql.raw("CREATE INDEX IF NOT EXISTS releases_search_package_live ON releases (package_id) WHERE NOT is_yanked").run()
    }
    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("DROP INDEX IF EXISTS releases_search_package_live").run()
        try await sql.raw("DROP INDEX IF EXISTS releases_search_description_trgm").run()
        try await sql.raw("DROP INDEX IF EXISTS scopes_search_name_trgm").run()
        try await sql.raw("DROP INDEX IF EXISTS packages_search_name_trgm").run()
        // pg_trgm may predate this migration or serve another schema. Never drop shared extensions.
    }
}
