import FluentKit
import Foundation
import SQLKit
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Reads a local, gateway-owned Caddy file spool. No log content or download credentials are printed.
public struct DownloadDeliverySpool: Sendable {
    let directory: URL
    private static let activeName = "deliveries.log"
    private static let maximumRead = 1_048_576

    public init(directory: URL) { self.directory = directory }

    public enum SpoolError: Error {
        case invalidFile, missingActiveFile, missingCheckpoint, truncatedFile, unfinishedRotatedLine, lineTooLarge
    }

    private struct Cursor: Sendable, Equatable {
        let device: String
        let inode: String
        let offset: Int64

        func sameFile(_ other: Self) -> Bool { device == other.device && inode == other.inode }
    }

    private struct Batch: Sendable {
        let next: Cursor
        let events: [DownloadDeliveryEvent]
    }

    public enum Progress: Equatable, Sendable {
        case advanced, caughtUp, waitingForCompleteLine
    }

    private enum ReadResult {
        case batch(Batch), caughtUp, waitingForCompleteLine
    }

    public static func automaticUsageBillingAllowed(
        afterDrainingSpool drained: Bool, on database: any Database, at: Date = Date()
    ) async throws -> Bool {
        if drained { return true }
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let mode = try await sql.raw("""
            SELECT EXISTS (
              SELECT 1 FROM download_transfer_billing_cutover WHERE effective_at <= \(bind: at)
            ) AS measured
            """).first()
        return try mode?.decode(column: "measured", as: Bool.self) == false
    }

    public func drainAvailable(on database: any Database) async throws -> Bool {
        do {
            // Keep each worker cycle bounded and give other scheduled jobs a chance to run.
            for _ in 0..<4 {
                try Task.checkCancellation()
                switch try await collect(on: database) {
                case .caughtUp:
                    try await recordDrain(on: database, ready: true)
                    return true
                case .waitingForCompleteLine:
                    try await recordDrain(on: database, ready: false)
                    return false
                case .advanced: continue
                }
            }
            try await recordDrain(on: database, ready: false)
            return false
        } catch {
            try? await recordDrain(on: database, ready: false)
            throw error
        }
    }

    private func recordDrain(on database: any Database, ready: Bool) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("""
            UPDATE download_delivery_spool_checkpoint
            SET drained_at = CASE WHEN \(bind: ready) THEN clock_timestamp() ELSE NULL END
            WHERE singleton
            """).run()
    }

    @discardableResult
    public func collect(on database: any Database) async throws -> Progress {
        let before = try await cursor(on: database)
        let batch: Batch
        switch try readBatch(from: before) {
        case .caughtUp: return .caughtUp
        case .waitingForCompleteLine: return .waitingForCompleteLine
        case .batch(let value): batch = value
        }
        return try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            let lock = try await sql.raw("SELECT pg_try_advisory_xact_lock(41204236) AS acquired").first()
            guard try lock?.decode(column: "acquired", as: Bool.self) == true,
                  try await cursor(on: tx) == before else { return .advanced }
            let deliveries = FluentDownloadDeliveryStore(database: tx)
            for event in batch.events {
                _ = try await deliveries.record(event)
            }
            try await sql.raw("""
                INSERT INTO download_delivery_spool_checkpoint (singleton, device, inode, byte_offset)
                VALUES (TRUE, \(bind: batch.next.device), \(bind: batch.next.inode), \(bind: batch.next.offset))
                ON CONFLICT (singleton) DO UPDATE SET device = EXCLUDED.device, inode = EXCLUDED.inode,
                  byte_offset = EXCLUDED.byte_offset
                """).run()
            return .advanced
        }
    }

    private func cursor(on database: any Database) async throws -> Cursor? {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        guard let row = try await sql.raw("""
            SELECT device, inode, byte_offset FROM download_delivery_spool_checkpoint WHERE singleton
            """).first() else { return nil }
        return try Cursor(device: row.decode(column: "device", as: String.self),
                          inode: row.decode(column: "inode", as: String.self),
                          offset: row.decode(column: "byte_offset", as: Int64.self))
    }

    private func readBatch(from checkpoint: Cursor?) throws -> ReadResult {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let rolled = names.filter { $0.hasPrefix("deliveries-") && $0.hasSuffix(".log") }.sorted()
        guard names.contains(Self.activeName) else { throw SpoolError.missingActiveFile }
        let ordered = rolled + [Self.activeName]
        var located = checkpoint == nil
        for name in ordered {
            let descriptor = open(directory.appendingPathComponent(name).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard descriptor >= 0 else { throw SpoolError.invalidFile }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw SpoolError.invalidFile }
            let identity = Cursor(device: String(info.st_dev), inode: String(info.st_ino), offset: 0)
            let offset: Int64
            if !located {
                guard let checkpoint, identity.sameFile(checkpoint) else { continue }
                located = true
                offset = checkpoint.offset
            } else {
                offset = 0
            }
            guard offset <= info.st_size else { throw SpoolError.truncatedFile }
            try handle.seek(toOffset: UInt64(offset))
            let input = try handle.read(upToCount: Self.maximumRead) ?? Data()
            if input.isEmpty {
                if name == Self.activeName, checkpoint?.sameFile(identity) != true {
                    return .batch(Batch(next: identity, events: []))
                }
                continue
            }
            guard let end = input.lastIndex(of: 10) else {
                if input.count == Self.maximumRead { throw SpoolError.lineTooLarge }
                if name != Self.activeName { throw SpoolError.unfinishedRotatedLine }
                return .waitingForCompleteLine
            }
            if name != Self.activeName && input.count < Self.maximumRead && end != input.index(before: input.endIndex) {
                throw SpoolError.unfinishedRotatedLine
            }
            let events = try input[...end].split(separator: 10).compactMap {
                try DownloadDeliveryEvent.decodeAccessLog(Data($0))
            }
            let next = Cursor(device: identity.device, inode: identity.inode,
                              offset: offset + Int64(input.distance(from: input.startIndex, to: end) + 1))
            return .batch(Batch(next: next, events: events))
        }
        guard located else { throw SpoolError.missingCheckpoint }
        return .caughtUp
    }
}

public struct CreateDownloadDeliverySpoolCheckpoint: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        try await sql.raw("""
            CREATE TABLE download_delivery_spool_checkpoint (
              singleton BOOLEAN PRIMARY KEY DEFAULT TRUE CHECK (singleton),
              device TEXT NOT NULL, inode TEXT NOT NULL,
              byte_offset BIGINT NOT NULL CHECK (byte_offset >= 0)
            )
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema("download_delivery_spool_checkpoint").delete()
    }
}
