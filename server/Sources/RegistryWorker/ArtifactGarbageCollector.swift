import Foundation
import RegistryCore
import SotoS3

struct ArtifactGarbageCollector: Sendable {
    enum CollectorError: Error { case invalidPagination }

    let claims: ArtifactStorageClaims
    let list: @Sendable (String?) async throws -> S3.ListObjectsV2Output
    let head: @Sendable (String) async throws -> S3.HeadObjectOutput
    let delete: @Sendable (String) async throws -> Void
    let onDeleted: @Sendable () -> Void

    static func live(claims: ArtifactStorageClaims, deletionClient: S3ArtifactDeletionClient,
                     onDeleted: @escaping @Sendable () -> Void) -> Self {
        Self(claims: claims,
             list: { try await deletionClient.list(continuationToken: $0) },
             head: { try await deletionClient.head(storageKey: $0) },
             delete: { try await deletionClient.delete(storageKey: $0) }, onDeleted: onDeleted)
    }

    func sweep(olderThan cutoff: Date) async throws -> Int {
        var token: String?
        var seenTokens: Set<String> = []
        var deleted = 0
        while true {
            try Task.checkCancellation()
            let page = try await list(token)
            guard let truncated = page.isTruncated else { throw CollectorError.invalidPagination }
            var next: String?
            if truncated {
                guard let value = page.nextContinuationToken, !value.isEmpty, seenTokens.insert(value).inserted else {
                    throw CollectorError.invalidPagination
                }
                next = value
            }
            for object in page.contents ?? [] {
                try Task.checkCancellation()
                guard let key = object.key, SourceArchiveStorageKey.isCanonical(key),
                      let listedDate = object.lastModified, listedDate < cutoff,
                      let claim = try await claims.beginDeleting(storageKey: key) else { continue }
                let modified: Date?
                do {
                    modified = try await head(key).lastModified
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
                // From here, any error/cancellation may conceal a completed or still-running DELETE.
                try await delete(key)
                deleted += 1
                onDeleted()
                try await claims.finishDeleting(claim)
            }
            if !truncated { return deleted }
            token = next
        }
    }
}
