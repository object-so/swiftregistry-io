import FluentKit
import Crypto
import Foundation
import SQLKit

public protocol TransferLedger: Sendable {
    func record(storageKey: String, requester: String, at: Date) async throws
}

public enum BillingPersistenceError: Error {
    case sqlRequired, artifactNotFound
}

public struct FluentTransferLedger: TransferLedger, @unchecked Sendable {
    let database: any Database

    public init(database: any Database) { self.database = database }

    public static func bucketStart(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 600) * 600)
    }

    public func record(storageKey: String, requester: String, at: Date = Date()) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        // 요청자의 조직과 무관하게 패키지 소유 조직에 귀속한다.
        let rows = try await sql.raw("""
            SELECT a.id, s.organization_id, a.byte_size
            FROM artifacts a JOIN releases r ON r.id = a.release_id
            JOIN packages p ON p.id = r.package_id JOIN scopes s ON s.id = p.scope_id
            WHERE a.storage_key = \(bind: storageKey) AND a.kind = 'source_archive'
            """).all()
        guard rows.count == 1, let row = rows.first else { throw BillingPersistenceError.artifactNotFound }
        let artifactID = try row.decode(column: "id", as: UUID.self)
        let organizationID = try row.decode(column: "organization_id", as: UUID.self)
        let bytes = try row.decode(column: "byte_size", as: Int64.self)
        try await record(organizationID: organizationID, artifactID: artifactID, requester: requester, bytes: bytes, at: at)
    }

    public func record(organizationID: UUID, artifactID: UUID, requester: String, bytes: Int64, at: Date) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let bucket = Self.bucketStart(at)
        let source = "\(organizationID):\(artifactID):\(requester):\(Int64(bucket.timeIntervalSince1970))"
        let fingerprint = SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        try await sql.raw("""
            WITH recorded AS (
              INSERT INTO transfer_records (id, organization_id, artifact_id, requester, bucket_start, bytes, created_at)
              VALUES (\(bind: UUID()), \(bind: organizationID), \(bind: artifactID), \(bind: requester),
                      \(bind: bucket), \(bind: bytes), \(bind: at))
              ON CONFLICT (organization_id, artifact_id, requester, bucket_start) DO NOTHING
              RETURNING id, organization_id, bucket_start, bytes, created_at
            )
            INSERT INTO billing_usage_entries (id, source_key, organization_id, environment, bucket_start, bytes, created_at, usage_authorization_id)
            SELECT r.id, \(bind: fingerprint), r.organization_id, s.environment, r.bucket_start, r.bytes, r.created_at,
                   CASE WHEN s.status <> 'canceled' AND s.billing_key IS NOT NULL AND s.usage_authorized_at <= \(bind: at)
                     THEN s.usage_authorization_id ELSE NULL END
            FROM recorded r JOIN organization_subscriptions s ON s.organization_id = r.organization_id
            WHERE s.tier = 'pro' AND s.overage_enabled_at <= \(bind: at) AND s.current_period_start <= \(bind: at)
              AND \(bind: at) < s.current_period_end + CASE WHEN s.status = 'past_due' THEN INTERVAL '3 days' ELSE INTERVAL '0 days' END
              AND NOT EXISTS (SELECT 1 FROM download_transfer_billing_cutover WHERE effective_at <= \(bind: at))
            ON CONFLICT (source_key) DO NOTHING
            """).run()
    }
}
