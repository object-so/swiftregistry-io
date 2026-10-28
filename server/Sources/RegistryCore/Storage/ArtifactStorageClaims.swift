import FluentKit
import Foundation
import SQLKit
import Crypto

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

    /// Persist the intent before external I/O; a missing audit must prevent DELETE.
    public func recordDeletionIntent(_ claim: Claim, versionID: String) async throws {
        guard !versionID.isEmpty else { throw ClaimError.invalidKey }
        try await database.transaction { tx in
            try await Self.requireDeleting(claim, on: tx)
            let event = try Self.deletionAudit(claim, versionID: versionID, completed: false)
            try await event.create(on: tx)
        }
    }

    /// S3 cannot share this transaction. Receipt failure retains the already-fenced claim.
    public func finishDeleting(_ claim: Claim, versionID: String) async throws {
        try await database.transaction { tx in
            try await Self.requireDeleting(claim, on: tx)
            let expected = try Self.deletionAudit(claim, versionID: versionID, completed: false)
            guard let intent = try await AuditEvent.find(claim.owner, on: tx),
                  intent.action == expected.action, intent.subject == expected.subject,
                  intent.outcome == .requested, intent.detail == expected.detail,
                  intent.actorLabel == expected.actorLabel,
                  intent.$actor.id == nil, intent.$organization.id == nil else { throw ClaimError.staleClaim }
            try await Self.deletionAudit(claim, versionID: versionID, completed: true).create(on: tx)
            try await Self.remove(claim, phase: "deleting", on: tx)
        }
    }

    private static func requireDeleting(_ claim: Claim, on database: any Database) async throws {
        let row = try await sql(database).raw("""
            SELECT owner FROM artifact_storage_claims
            WHERE storage_key = \(bind: claim.storageKey) AND owner = \(bind: claim.owner) AND phase = 'deleting'
            FOR UPDATE
            """).first()
        guard row != nil else { throw ClaimError.staleClaim }
    }

    private static func deletionAudit(_ claim: Claim, versionID: String, completed: Bool) throws -> AuditEvent {
        let versionHash = SHA256.hash(data: Data(versionID.utf8)).map { String(format: "%02x", $0) }.joined()
        let detail = try JSONSerialization.data(withJSONObject: ["requestId": claim.owner.uuidString.lowercased(),
                                                               "versionIdHash": versionHash], options: [.sortedKeys])
        return try AuditEvent(id: completed ? nil : claim.owner, actorLabel: "artifact-gc worker",
                              action: completed ? "artifact.gc.delete.succeeded" : "artifact.gc.delete.requested",
                              subject: LogRedactor().redactAuditPayload(claim.storageKey),
                              detail: String(decoding: detail, as: UTF8.self), outcome: completed ? .success : .requested)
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
