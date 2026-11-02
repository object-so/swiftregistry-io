import FluentKit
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
        try await sql.raw("""
            INSERT INTO transfer_records (id, organization_id, artifact_id, requester, bucket_start, bytes, created_at)
            VALUES (\(bind: UUID()), \(bind: organizationID), \(bind: artifactID), \(bind: requester),
                    \(bind: Self.bucketStart(at)), \(bind: bytes), \(bind: at))
            ON CONFLICT (organization_id, artifact_id, requester, bucket_start) DO NOTHING
            """).run()
    }
}
