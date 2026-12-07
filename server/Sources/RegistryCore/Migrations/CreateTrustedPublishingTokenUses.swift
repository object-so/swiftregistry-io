import FluentKit
import SQLKit

public struct CreateTrustedPublishingTokenUses: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw TrustedPublishingExchange.Failure.sqlRequired }
        try await sql.raw("""
            CREATE TABLE trusted_publishing_token_uses (
                token_hash BYTEA PRIMARY KEY CHECK (octet_length(token_hash) = 32),
                expires_at TIMESTAMPTZ NOT NULL
            )
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema("trusted_publishing_token_uses").delete()
    }
}
