import FluentKit
import SQLKit

public struct AddReleasePublishAuthorization: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
        try await sql.raw("""
            ALTER TABLE releases ADD COLUMN publish_authorization_kind TEXT
                CHECK (publish_authorization_kind IN ('registryToken', 'serviceAccount', 'trustedPublisher'))
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(Release.schema).deleteField("publish_authorization_kind").update()
    }
}
