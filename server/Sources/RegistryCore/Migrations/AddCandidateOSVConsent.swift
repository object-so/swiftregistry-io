import FluentKit
import SQLKit

public struct AddCandidateOSVConsent: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
        try await sql.raw("ALTER TABLE package_supply_chain_policies ADD COLUMN allow_external_osv BOOLEAN NOT NULL DEFAULT false").run()
    }

    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw TrustedPublishCredentials.Failure.sqlRequired }
        try await sql.raw("ALTER TABLE package_supply_chain_policies DROP COLUMN allow_external_osv").run()
    }
}
