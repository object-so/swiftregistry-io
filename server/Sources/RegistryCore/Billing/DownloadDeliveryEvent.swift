import FluentKit
import Foundation
import SQLKit

public struct DownloadDeliveryEvent: Sendable, Equatable {
    public let id: UUID
    public let referenceID: UUID
    public let source: DownloadTransferReference.Source
    public let status: Int
    public let bytes: Int64
    public let observedAt: Date

    public struct InvalidLog: Error {}

    private struct AccessLog: Decodable {
        struct Request: Decodable { let method: String? }
        let transferEvent: String?
        let transferReference: String?
        let transferSource: String?
        let status: Int?
        let size: Int64?
        let request: Request?
        let ts: Double?

        enum CodingKeys: String, CodingKey {
            case transferEvent = "transfer_event"
            case transferReference = "transfer_reference"
            case transferSource = "transfer_source"
            case status, size, request, ts
        }
    }

    public static func decodeAccessLog(_ line: Data) throws -> Self? {
        let row = try JSONDecoder().decode(AccessLog.self, from: line)
        guard let event = row.transferEvent else { return nil }
        guard let id = UUID(uuidString: event),
              let reference = row.transferReference.flatMap(UUID.init(uuidString:)),
              let source = row.transferSource.flatMap(DownloadTransferReference.Source.init(rawValue:)),
              let method = row.request?.method, let status = row.status, let size = row.size, size >= 0,
              let seconds = row.ts, (0...Date.distantFuture.timeIntervalSince1970).contains(seconds),
              source != .registry || id == reference else { throw InvalidLog() }
        guard method == "GET", status == 200 || status == 206, size > 0 else { return nil }
        return Self(id: id, referenceID: reference, source: source, status: status, bytes: size,
                    observedAt: Date(timeIntervalSince1970: seconds))
    }
}

public struct FluentDownloadDeliveryStore: Sendable {
    public enum Result: Sendable { case recorded, duplicate }
    public enum Rejection: Error { case invalidReference, conflictingEvent }

    let database: any Database

    public init(database: any Database) {
        self.database = database
    }

    public func record(_ event: DownloadDeliveryEvent) async throws -> Result {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        // Only server-authorized references can enter the ledger. Keep trace IDs immutable across retried imports.
        let inserted = try await sql.raw("""
            WITH recorded AS (
              INSERT INTO download_delivery_events (id, reference_id, status, bytes, observed_at)
              SELECT \(bind: event.id), r.id, \(bind: event.status), \(bind: event.bytes), \(bind: event.observedAt)
              FROM download_transfer_references r
              WHERE r.id = \(bind: event.referenceID) AND r.source = \(bind: event.source.rawValue)
                AND \(bind: event.bytes) <= r.maximum_bytes AND r.issued_at <= \(bind: event.observedAt)
                AND (r.source <> 'registry' OR r.id = \(bind: event.id))
              ON CONFLICT (id) DO NOTHING
              RETURNING id, reference_id, bytes, observed_at
            ), charged_usage AS (
              INSERT INTO billing_usage_entries
                (id, source_key, organization_id, usage_authorization_id, environment, bucket_start, bytes, created_at)
              SELECT d.id, 'delivery:' || d.id::text, r.organization_id, r.usage_authorization_id,
                     r.billing_environment, \(bind: FluentTransferLedger.bucketStart(event.observedAt)), d.bytes, d.observed_at
              FROM recorded d JOIN download_transfer_references r ON r.id = d.reference_id
              JOIN download_transfer_billing_cutover c ON c.effective_at <= r.issued_at
              WHERE r.billing_environment IS NOT NULL
              RETURNING id
            )
            SELECT id FROM recorded
            """).first()
        if inserted != nil { return .recorded }
        let prior = try await sql.raw("""
            SELECT (e.reference_id = \(bind: event.referenceID) AND e.status = \(bind: event.status)
                    AND e.bytes = \(bind: event.bytes) AND e.observed_at = \(bind: event.observedAt)
                    AND r.source = \(bind: event.source.rawValue)) AS identical
            FROM download_delivery_events e JOIN download_transfer_references r ON r.id = e.reference_id
            WHERE e.id = \(bind: event.id)
            """).first()
        guard let prior else { throw Rejection.invalidReference }
        guard try prior.decode(column: "identical", as: Bool.self) else { throw Rejection.conflictingEvent }
        return .duplicate
    }
}

public struct CreateDownloadDeliveryEvents: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("""
            CREATE TABLE download_delivery_events (
              id UUID PRIMARY KEY,
              reference_id UUID NOT NULL REFERENCES download_transfer_references(id),
              status INT NOT NULL CHECK (status IN (200, 206)),
              bytes BIGINT NOT NULL CHECK (bytes > 0),
              observed_at TIMESTAMPTZ NOT NULL
            )
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema("download_delivery_events").delete()
    }
}
