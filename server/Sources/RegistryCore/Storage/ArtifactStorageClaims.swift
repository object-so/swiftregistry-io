import FluentKit
import Foundation
import SQLKit

/// Shared publisher/collector fencing. Deleting claims never expire: an ambiguous DELETE may still be in flight.
public struct ArtifactStorageClaims: Sendable {
    public struct Claim: Sendable {
        public let storageKey: String
        public let owner: UUID
    }

    public enum ClaimError: Error, Sendable { case invalidKey, staleClaim, unsupportedDatabase, nestedTransaction }

    private let database: any Database

    public init(database: any Database) throws {
        // Returning a claim inside an outer transaction would not durably fence object-storage I/O.
        guard !database.inTransaction else { throw ClaimError.nestedTransaction }
        self.database = database
    }

    public func beginPublishing(storageKey: String) async throws -> Claim? {
        guard SourceArchiveStorageKey.isCanonical(storageKey) else { throw ClaimError.invalidKey }
        let sql = try Self.sql(database)
        let owner = UUID()
        let row = try await sql.raw("""
            INSERT INTO artifact_storage_claims (storage_key, owner, phase, lease_expires_at)
            VALUES (\(bind: storageKey), \(bind: owner), 'publishing', clock_timestamp() + INTERVAL '15 minutes')
            ON CONFLICT (storage_key) DO UPDATE
            SET owner = EXCLUDED.owner, phase = EXCLUDED.phase, lease_expires_at = EXCLUDED.lease_expires_at
            WHERE artifact_storage_claims.phase = 'publishing'
              AND artifact_storage_claims.lease_expires_at <= clock_timestamp()
            RETURNING owner
            """).first()
        return row == nil ? nil : Claim(storageKey: storageKey, owner: owner)
    }

    public func releasePublishing(_ claim: Claim) async throws {
        try await Self.remove(claim, phase: "publishing", on: database)
    }

    /// The callback contains only the DB persistence transaction, never object-storage I/O.
    public func withPublishingClaim<T: Sendable>(_ claim: Claim, _ body: @escaping @Sendable (any Database) async throws -> T) async throws -> T {
        try await database.transaction { tx in
            let sql = try Self.sql(tx)
            // Lock first, then check the deadline with the DB clock after any lock wait.
            try await sql.raw("SELECT owner FROM artifact_storage_claims WHERE storage_key = \(bind: claim.storageKey) FOR UPDATE").run()
            let row = try await sql.raw("""
                SELECT owner FROM artifact_storage_claims
                WHERE storage_key = \(bind: claim.storageKey) AND owner = \(bind: claim.owner)
                  AND phase = 'publishing' AND lease_expires_at > clock_timestamp()
                """).first()
            guard row != nil else { throw ClaimError.staleClaim }
            let result = try await body(tx)
            try await Self.remove(claim, phase: "publishing", on: tx)
            return result
        }
    }

    public func beginDeleting(storageKey: String) async throws -> Claim? {
        guard SourceArchiveStorageKey.isCanonical(storageKey) else { throw ClaimError.invalidKey }
        return try await database.transaction { tx in
            let sql = try Self.sql(tx)
            try await sql.raw("SET TRANSACTION ISOLATION LEVEL READ COMMITTED").run()
            let owner = UUID()
            let row = try await sql.raw("""
                INSERT INTO artifact_storage_claims (storage_key, owner, phase, lease_expires_at)
                VALUES (\(bind: storageKey), \(bind: owner), 'deleting', NULL)
                ON CONFLICT (storage_key) DO UPDATE
                SET owner = EXCLUDED.owner, phase = EXCLUDED.phase, lease_expires_at = NULL
                WHERE artifact_storage_claims.phase = 'publishing'
                  AND artifact_storage_claims.lease_expires_at <= clock_timestamp()
                RETURNING owner
                """).first()
            guard row != nil else { return nil }
            let claim = Claim(storageKey: storageKey, owner: owner)
            // Separate READ COMMITTED statement sees a publisher that committed while the upsert waited.
            let reference = try await sql.raw("SELECT 1 FROM artifacts WHERE storage_key = \(bind: storageKey) LIMIT 1").first()
            if reference != nil {
                try await Self.remove(claim, phase: "deleting", on: tx)
                return nil
            }
            return claim
        }
    }

    /// Call only after a definitive, single-attempt DELETE completion. Errors/cancellation retain the claim.
    public func finishDeleting(_ claim: Claim) async throws {
        try await Self.remove(claim, phase: "deleting", on: database)
    }

    /// Only before any DELETE can have started; never use to recover an ambiguous storage request.
    public func abandonDeletingBeforeRequest(_ claim: Claim) async throws {
        try await Self.remove(claim, phase: "deleting", on: database)
    }

    private static func sql(_ database: any Database) throws -> any SQLDatabase {
        guard let sql = database as? any SQLDatabase else { throw ClaimError.unsupportedDatabase }
        return sql
    }

    private static func remove(_ claim: Claim, phase: String, on database: any Database) async throws {
        try await sql(database).raw("""
            DELETE FROM artifact_storage_claims
            WHERE storage_key = \(bind: claim.storageKey) AND owner = \(bind: claim.owner) AND phase = \(bind: phase)
            """).run()
    }
}

public struct CreateArtifactStorageClaims: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw ArtifactStorageClaims.ClaimError.unsupportedDatabase }
        try await sql.raw("""
            CREATE TABLE IF NOT EXISTS artifact_storage_claims (
                storage_key TEXT PRIMARY KEY,
                owner UUID NOT NULL,
                phase TEXT NOT NULL,
                lease_expires_at TIMESTAMPTZ,
                CONSTRAINT artifact_storage_claim_phase CHECK (
                    (phase = 'publishing' AND lease_expires_at IS NOT NULL)
                    OR (phase = 'deleting' AND lease_expires_at IS NULL)
                )
            )
            """).run()
        try await sql.raw("CREATE INDEX IF NOT EXISTS artifacts_storage_key_idx ON artifacts (storage_key)").run()
    }

    public func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw ArtifactStorageClaims.ClaimError.unsupportedDatabase }
        try await sql.raw("DROP INDEX IF EXISTS artifacts_storage_key_idx").run()
        try await sql.raw("DROP TABLE IF EXISTS artifact_storage_claims").run()
    }
}
