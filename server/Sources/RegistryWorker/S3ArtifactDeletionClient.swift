import AsyncHTTPClient
import NIOCore
import RegistryCore
import SotoCore
import SotoS3

/// Collector-only transport. The caller must hold a durable deleting claim before sending a DELETE.
/// The owner must call shutdown() to release both SDK and HTTP resources.
final class S3ArtifactDeletionClient: Sendable {
    private let http: HTTPClient
    private let client: AWSClient
    private let s3: S3
    private let bucket: String

    init(credentialProvider: CredentialProviderFactory, region: Region, endpoint: String?, bucket: String, timeout: TimeAmount, options: AWSServiceConfig.Options = []) {
        var configuration = HTTPClient.Configuration()
        configuration.redirectConfiguration = .disallow
        configuration.connectionPool.retryConnectionEstablishment = false
        // Exclude HTTP/2 stream/GOAWAY replay from the collector's single-transmission boundary.
        configuration.httpVersion = .http1Only
        let http = HTTPClient(configuration: configuration)
        let client = AWSClient(credentialProvider: credentialProvider, retryPolicy: .noRetry, httpClient: http)
        self.http = http
        self.client = client
        self.bucket = bucket
        s3 = S3(client: client, region: region, endpoint: endpoint, timeout: timeout, options: options)
    }

    func delete(storageKey: String) async throws {
        guard SourceArchiveStorageKey.isCanonical(storageKey) else { throw ArtifactStorageClaims.ClaimError.invalidKey }
        _ = try await s3.deleteObject(.init(bucket: bucket, key: storageKey))
    }

    func list(continuationToken: String?) async throws -> S3.ListObjectsV2Output {
        try await s3.listObjectsV2(.init(bucket: bucket, continuationToken: continuationToken))
    }

    func head(storageKey: String) async throws -> S3.HeadObjectOutput {
        guard SourceArchiveStorageKey.isCanonical(storageKey) else { throw ArtifactStorageClaims.ClaimError.invalidKey }
        return try await s3.headObject(.init(bucket: bucket, key: storageKey))
    }

    static func isObjectAbsent(_ error: any Error) -> Bool {
        if let s3 = error as? S3ErrorType, s3 == .notFound || s3 == .noSuchKey { return true }
        if let raw = error as? AWSRawError, raw.context.responseCode == .notFound { return true }
        return false
    }

    func shutdown() async throws {
        do { try await client.shutdown() }
        catch { try? await http.shutdown(); throw error }
        try await http.shutdown()
    }
}
