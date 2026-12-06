import FluentKit
import Foundation
import SQLKit

public struct DownloadTransferReference: Sendable, Equatable {
    public enum Source: String, Sendable { case registry, signed }

    public let id: UUID
    public let source: Source
    public let maximumBytes: Int64
    public let issuedAt: Date

    public init(id: UUID, source: Source, maximumBytes: Int64, issuedAt: Date) {
        self.id = id
        self.source = source
        self.maximumBytes = maximumBytes
        self.issuedAt = issuedAt
    }
}

public protocol DownloadTransferReferenceStore: Sendable {
    func bind(_ reference: DownloadTransferReference, storageKey: String) async throws
}

public struct FluentDownloadTransferReferenceStore: DownloadTransferReferenceStore, Sendable {
    let database: any Database

    public init(database: any Database) {
        self.database = database
    }

    public struct UnboundArtifact: Error {}

    public func bind(_ reference: DownloadTransferReference, storageKey: String) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        // Snapshot ownership at authorization, even if the artifact is removed before metering.
        let row = try await sql.raw("""
            INSERT INTO download_transfer_references
                (id, source, organization_id, artifact_id, maximum_bytes, issued_at, billing_environment, usage_authorization_id)
            SELECT \(bind: reference.id), \(bind: reference.source.rawValue), s.organization_id, a.id,
                   \(bind: reference.maximumBytes), \(bind: reference.issuedAt), subscription.environment,
                   CASE WHEN subscription.status <> 'canceled' AND subscription.billing_key IS NOT NULL AND
                             subscription.usage_authorized_at <= \(bind: reference.issuedAt)
                     THEN subscription.usage_authorization_id ELSE NULL END
            FROM artifacts a JOIN releases r ON r.id = a.release_id
            JOIN packages p ON p.id = r.package_id JOIN scopes s ON s.id = p.scope_id
            LEFT JOIN organization_subscriptions subscription ON subscription.organization_id = s.organization_id
              AND subscription.tier = 'pro'
              AND subscription.overage_enabled_at <= \(bind: reference.issuedAt)
              AND subscription.current_period_start <= \(bind: reference.issuedAt)
              AND \(bind: reference.issuedAt) < subscription.current_period_end +
                  CASE WHEN subscription.status = 'past_due' THEN INTERVAL '3 days' ELSE INTERVAL '0 days' END
            WHERE a.storage_key = \(bind: storageKey) AND a.kind = 'source_archive'
              AND \(bind: reference.maximumBytes) BETWEEN 0 AND a.byte_size
              AND (\(bind: reference.source.rawValue) <> 'signed' OR \(bind: reference.maximumBytes) = a.byte_size)
            RETURNING id
            """).first()
        guard row != nil else { throw UnboundArtifact() }
    }
}

public struct CreateDownloadTransferReferences: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("""
            CREATE TABLE download_transfer_references (
              id UUID PRIMARY KEY,
              source TEXT NOT NULL CHECK (source IN ('registry', 'signed')),
              organization_id UUID NOT NULL,
              artifact_id UUID NOT NULL,
              maximum_bytes BIGINT NOT NULL CHECK (maximum_bytes >= 0),
              issued_at TIMESTAMPTZ NOT NULL
            )
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema("download_transfer_references").delete()
    }
}
