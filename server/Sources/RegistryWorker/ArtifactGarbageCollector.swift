import Foundation
import RegistryCore
import SotoS3

struct ArtifactGarbageCollector: Sendable {
    enum CollectorError: Error { case invalidPagination, missingVersionID }

    private struct Cursor: Hashable {
        let key: String
        let versionID: String?
    }

    let claims: ArtifactStorageClaims
    let list: @Sendable (String?, String?) async throws -> S3.ListObjectVersionsOutput
    let head: @Sendable (String, String) async throws -> S3.HeadObjectOutput
    let delete: @Sendable (String, String) async throws -> Void
    let onDeleted: @Sendable () -> Void

    static func live(claims: ArtifactStorageClaims, deletionClient: S3ArtifactDeletionClient,
                     onDeleted: @escaping @Sendable () -> Void) -> Self {
        Self(claims: claims,
             list: { try await deletionClient.list(keyMarker: $0, versionIDMarker: $1) },
             head: { try await deletionClient.head(storageKey: $0, versionID: $1) },
             delete: { try await deletionClient.delete(storageKey: $0, versionID: $1) }, onDeleted: onDeleted)
    }

    func sweep(olderThan cutoff: Date) async throws -> Int {
        var cursor: Cursor?
        var seenTokens: Set<Cursor> = []
        var deleted = 0
        while true {
            try Task.checkCancellation()
            let page = try await list(cursor?.key, cursor?.versionID)
            guard let truncated = page.isTruncated else { throw CollectorError.invalidPagination }
            var next: Cursor?
            if truncated {
                guard let key = page.nextKeyMarker, !key.isEmpty else { throw CollectorError.invalidPagination }
                // Unversioned buckets emit an empty version marker at a key boundary.
                let version = page.nextVersionIdMarker.flatMap { $0.isEmpty ? nil : $0 }
                let value = Cursor(key: key, versionID: version)
                guard seenTokens.insert(value).inserted else { throw CollectorError.invalidPagination }
                next = value
            }
            // Markers contain no archive bytes; keep them so hidden versions never become current.
            for object in page.versions ?? [] {
                try Task.checkCancellation()
                guard let key = object.key, SourceArchiveStorageKey.isCanonical(key),
                      let listedDate = object.lastModified, listedDate < cutoff else { continue }
                guard let versionID = object.versionId, !versionID.isEmpty else { throw CollectorError.missingVersionID }
                guard let claim = try await claims.beginDeleting(storageKey: key) else { continue }
                let modified: Date?
                do {
                    modified = try await head(key, versionID).lastModified
                    try Task.checkCancellation()
                } catch {
                    try await claims.abandonDeletingBeforeRequest(claim)
                    if S3ArtifactDeletionClient.isObjectAbsent(error) { continue }
                    throw error
                }
                guard let modified, modified < cutoff else {
                    try await claims.abandonDeletingBeforeRequest(claim)
                    continue
                }
                do {
                    try await claims.recordDeletionIntent(claim, versionID: versionID)
                    try Task.checkCancellation()
                } catch {
                    try await claims.abandonDeletingBeforeRequest(claim)
                    throw error
                }
                // From here, any error/cancellation may conceal a completed or still-running DELETE.
                try await delete(key, versionID)
                deleted += 1
                onDeleted()
                try await claims.finishDeleting(claim, versionID: versionID)
            }
            if !truncated { return deleted }
            cursor = next
        }
    }
}
