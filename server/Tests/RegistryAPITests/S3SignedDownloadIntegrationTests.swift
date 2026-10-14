import XCTest
import AsyncHTTPClient
import NIOSSL
import SotoCore
import SotoS3
import SotoSignerV4
@testable import RegistryAPI

final class S3SignedDownloadIntegrationTests: XCTestCase {
    func testSignedDownloadAndExpiryWithTLS() async throws {
        guard ProcessInfo.processInfo.environment["RUN_S3_SIGNED_URL_INTEGRATION_TESTS"] == "1",
              let endpoint = ProcessInfo.processInfo.environment["SIGNED_URL_S3_ENDPOINT"],
              let caFile = ProcessInfo.processInfo.environment["SIGNED_URL_CA_FILE"] else {
            throw XCTSkip("HTTPS S3 fixture is not enabled")
        }
        let storageEndpoint = ProcessInfo.processInfo.environment["SIGNED_URL_S3_INTERNAL_ENDPOINT"] ?? endpoint
        var tls = TLSConfiguration.makeClientConfiguration()
        tls.trustRoots = .certificates(try NIOSSLCertificate.fromPEMFile(caFile))
        let http = HTTPClient(configuration: .init(tlsConfiguration: tls))
        let client = AWSClient(credentialProvider: .static(accessKeyId: "minioadmin", secretAccessKey: "minioadmin"), httpClient: http)
        var operation = "TLS readiness"
        do {
            let ready = try await http.execute(HTTPClientRequest(url: storageEndpoint + "/minio/health/ready"), timeout: .seconds(5))
            XCTAssertEqual(ready.status, .ok)
            _ = try await ready.body.collect(upTo: 1024)
            let s3 = S3(client: client, region: .useast1, endpoint: storageEndpoint)
            let bucket = "signed-download-fixture"
            operation = "bucket creation"
            do { _ = try await s3.createBucket(.init(bucket: bucket)) }
            catch let error as S3ErrorType where error == .bucketAlreadyOwnedByYou {}
            let store = S3ArtifactStore(s3: s3, bucket: bucket, logger: Logger(label: "fixture"), downloadEndpoint: endpoint)
            operation = "public download readiness"
            try await store.checkReady()
            let bytes: [UInt8] = [1, 2, 3]
            operation = "object put"
            try await store.put(storageKey: "fixture.zip", bytes: bytes, contentType: "application/zip")
            operation = "HEAD and signing"
            let signed = try await store.signedDownloadURL(storageKey: "fixture.zip", expectedByteCount: 3, expiresIn: 60)
            operation = "signed download"
            let good = try await http.execute(HTTPClientRequest(url: signed.absoluteString), timeout: .seconds(5))
            XCTAssertEqual(good.status, .ok)
            XCTAssertEqual(good.headers.first(name: "Content-Type"), "application/zip")
            XCTAssertEqual(good.headers.first(name: "Cache-Control"), "private, no-store")
            let body = try await good.body.collect(upTo: 1024)
            XCTAssertEqual(Array(body.readableBytesView), bytes)
            var unsigned = try XCTUnwrap(URLComponents(url: signed, resolvingAgainstBaseURL: false))
            unsigned.query = nil
            let plain = try XCTUnwrap(unsigned.url)
            operation = "anonymous rejection"
            let anonymous = try await http.execute(HTTPClientRequest(url: plain.absoluteString), timeout: .seconds(5))
            XCTAssertEqual(anonymous.status, .forbidden)
            _ = try await anonymous.body.collect(upTo: 4096)
            var tampered = try XCTUnwrap(URLComponents(url: signed, resolvingAgainstBaseURL: false))
            tampered.percentEncodedQuery = tampered.percentEncodedQuery?.split(separator: "&").map {
                $0.hasPrefix("X-Amz-Signature=") ? "X-Amz-Signature=" + String(repeating: "0", count: 64) : String($0)
            }.joined(separator: "&")
            operation = "signature tampering rejection"
            let invalid = try await http.execute(HTTPClientRequest(url: try XCTUnwrap(tampered.url).absoluteString), timeout: .seconds(5))
            XCTAssertEqual(invalid.status, .forbidden)
            _ = try await invalid.body.collect(upTo: 4096)
            let signer = AWSSigner(credentials: StaticCredential(accessKeyId: "minioadmin", secretAccessKey: "minioadmin"), name: "s3", region: "us-east-1")
            let expired = signer.signURL(url: plain, expires: .seconds(60), date: Date(timeIntervalSinceNow: -120))
            operation = "expired signature rejection"
            let rejected = try await http.execute(HTTPClientRequest(url: expired.absoluteString), timeout: .seconds(5))
            XCTAssertEqual(rejected.status, .forbidden)
            let expiredBody = try await rejected.body.collect(upTo: 4096)
            XCTAssertTrue(expiredBody.getString(at: expiredBody.readerIndex, length: expiredBody.readableBytes)?.lowercased().contains("expired") ?? false)
            operation = "object error mapping"
            for (key, size, expected) in [("missing.zip", Int64(3), ArtifactStoreError.objectNotFound), ("fixture.zip", Int64(4), .objectContentMismatch)] {
                do {
                    _ = try await store.signedDownloadURL(storageKey: key, expectedByteCount: size, expiresIn: 60)
                    XCTFail("Invalid object accepted")
                } catch { XCTAssertEqual(error as? ArtifactStoreError, expected) }
            }
            operation = "missing bucket mapping"
            let missingBucket = S3ArtifactStore(s3: s3, bucket: "missing-" + UUID().uuidString.lowercased(), logger: Logger(label: "fixture"), downloadEndpoint: endpoint)
            do {
                _ = try await missingBucket.signedDownloadURL(storageKey: "fixture.zip", expectedByteCount: 3, expiresIn: 60)
                XCTFail("Missing bucket accepted")
            } catch { XCTAssertEqual(error as? ArtifactStoreError, .storageUnavailable) }
        } catch {
            XCTFail("Failed fixture operation: \(operation)")
            try? await client.shutdown()
            try? await http.shutdown()
            throw error
        }
        try await client.shutdown()
        try await http.shutdown()
    }
}
