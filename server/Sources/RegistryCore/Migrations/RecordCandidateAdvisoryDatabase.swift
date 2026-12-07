import FluentKit
import SQLKit

public struct RecordCandidateAdvisoryDatabase: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
        try await sql.raw("""
            ALTER TABLE candidate_supply_chain_reports ADD COLUMN valid_until TIMESTAMPTZ,
            ADD COLUMN database_sha256 TEXT CHECK (database_sha256 ~ '^[0-9a-f]{64}$')
            """).run()
    }

    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
        try await sql.raw("ALTER TABLE candidate_supply_chain_reports DROP COLUMN database_sha256, DROP COLUMN valid_until").run()
    }
}
