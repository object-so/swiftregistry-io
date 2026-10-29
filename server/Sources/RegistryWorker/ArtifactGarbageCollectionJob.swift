import Vapor
import RegistryCore
import RegistryAPI

enum ArtifactGarbageCollectionError: Error, Equatable, Sendable {
    case writersNotFenced, invalidCutoff, storageNotConfigured, databaseNotConfigured
}

/// Run once, only after all writers use durable claims and older writers have drained.
func collectArtifactGarbage(on app: Application, olderThan cutoff: Date, writersFenced: Bool) async throws -> Int {
    guard writersFenced else { throw ArtifactGarbageCollectionError.writersNotFenced }
    guard cutoff.timeIntervalSince1970.isFinite, cutoff < Date() else { throw ArtifactGarbageCollectionError.invalidCutoff }
    guard let settings = try S3Settings.configuration() else { throw ArtifactGarbageCollectionError.storageNotConfigured }
    let claims = try ArtifactStorageClaims(database: app.db)
    let client = S3ArtifactDeletionClient(credentialProvider: settings.credentialProvider, region: settings.region,
        endpoint: settings.endpoint, bucket: settings.bucket, timeout: .seconds(30), options: settings.options)
    let deleted: Int
    do {
        let collector = ArtifactGarbageCollector.live(claims: claims, deletionClient: client, onDeleted: {
            // Emit confirmed increments even if a later page or claim cleanup fails.
            app.logger.notice("Artifact GC metric", metadata: ["metric": "artifact_gc_orphans_swept", "value": "1"])
        })
        deleted = try await collector.sweep(olderThan: cutoff)
    } catch {
        try? await client.shutdown()
        throw error
    }
    try await client.shutdown()
    return deleted
}
