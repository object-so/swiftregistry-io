import XCTVapor
import SotoCore
import SotoS3
@testable import RegistryAPI

final class S3SignedDownloadURLTests: XCTestCase {
    private actor HeadValidationFixture: AWSHTTPClient, CredentialProvider {
        private var validated = false
        private(set) var headHost: String?

        func shutdown() async throws {}

        func getCredential(logger: Logger) async throws -> Credential {
            StaticCredential(accessKeyId: validated ? "after-head" : "before-head", secretAccessKey: "fixture-secret")
        }

        func execute(request: AWSHTTPRequest, timeout: TimeAmount, logger: Logger) async throws -> AWSHTTPResponse {
            XCTAssertEqual(request.method, .HEAD)
            headHost = request.url.host
            validated = true
            return AWSHTTPResponse(status: .ok, headers: ["Content-Length": "3"], body: .init(bytes: []))
        }
    }

    private actor ReadinessFixture: AWSHTTPClient {
        let status: HTTPResponseStatus
        let body: String
        private(set) var downloads = 0

        init(status: HTTPResponseStatus, body: String) {
            self.status = status
            self.body = body
        }

        func execute(request: AWSHTTPRequest, timeout: TimeAmount, logger: Logger) async throws -> AWSHTTPResponse {
            XCTAssertEqual(timeout, .seconds(2))
            if request.method == .HEAD {
                XCTAssertEqual(request.url.host, "minio")
                return AWSHTTPResponse(status: .ok, headers: [:], body: .init(bytes: []))
            }
            downloads += 1
            XCTAssertEqual(request.method, .GET)
            XCTAssertEqual(request.url.host, "downloads.example")
            XCTAssertEqual(request.url.path, "/artifacts/.readyz-probe")
            XCTAssertTrue(request.url.query?.contains("X-Amz-Signature=") == true)
            if status == .serviceUnavailable { throw URLError(.cannotFindHost) }
            return AWSHTTPResponse(status: status, headers: [:], body: .init(bytes: Array(body.utf8)))
        }
    }

    func testReadinessChecksPublicSignedDownloadRoute() async throws {
        for (status, body, ready) in [
            (HTTPResponseStatus.notFound, "<Error><Code>NoSuchKey</Code></Error>", true),
            (.notFound, "<html>wrong route</html>", false),
            (.forbidden, "<Error><Code>AccessDenied</Code></Error>", false),
            (.ok, "wrong route", false),
            (.notFound, "<Code>NoSuchKey</Code>" + String(repeating: "x", count: 4097), false),
            (.serviceUnavailable, "", false),
        ] {
            let fixture = ReadinessFixture(status: status, body: body)
            let client = AWSClient(credentialProvider: .static(accessKeyId: "fixture", secretAccessKey: "fixture"), httpClient: fixture)
            do {
                let store = S3ArtifactStore(s3: S3(client: client, region: .useast1, endpoint: "http://minio:9000"),
                                            bucket: "artifacts", logger: Logger(label: "fixture"),
                                            downloadEndpoint: "https://downloads.example")
                do {
                    try await store.checkReady()
                    XCTAssertTrue(ready, "Broken public route reported ready")
                } catch {
                    XCTAssertFalse(ready)
                    XCTAssertEqual(error as? ArtifactStoreError, .storageUnavailable)
                }
                let downloads = await fixture.downloads
                XCTAssertEqual(downloads, 1)
            }
            try await client.shutdown()
        }
    }

    func testDownloadIsSignedAfterHeadValidation() async throws {
        let fixture = HeadValidationFixture()
        let client = AWSClient(credentialProvider: .custom { _ in fixture }, httpClient: fixture)
        do {
            let store = S3ArtifactStore(s3: S3(client: client, region: .useast1, endpoint: "https://storage.example"),
                                        bucket: "artifacts", logger: Logger(label: "fixture"))
            let reference = UUID()
            let url = try await store.signedDownloadURL(storageKey: "fixture.zip", expectedByteCount: 3, expiresIn: 60, transferReference: reference)
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(components.queryItems?.first { $0.name == "sr-transfer-id" }?.value, reference.uuidString.lowercased())
            let credential = try XCTUnwrap(components.queryItems?.first { $0.name == "X-Amz-Credential" }?.value)
            XCTAssertTrue(credential.hasPrefix("after-head/"), "URL signing must happen after HEAD completes")
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()
    }

    func testInternalHTTPStorageCanSignExternalHTTPSDownload() async throws {
        let fixture = HeadValidationFixture()
        let client = AWSClient(credentialProvider: .custom { _ in fixture }, httpClient: fixture)
        do {
            let store = S3ArtifactStore(s3: S3(client: client, region: .useast1, endpoint: "http://minio:9000"),
                                        bucket: "artifacts", logger: Logger(label: "fixture"),
                                        downloadEndpoint: "https://downloads.example:9443")
            let url = try await store.signedDownloadURL(storageKey: "fixture.zip", expectedByteCount: 3, expiresIn: 60)
            let headHost = await fixture.headHost
            XCTAssertEqual(headHost, "minio")
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "downloads.example")
            XCTAssertEqual(url.port, 9443)
            XCTAssertEqual(url.path, "/artifacts/fixture.zip")
            for invalidEndpoint in ["http://downloads.example", "https://downloads.example/prefix", "https://user:password@downloads.example", "https://downloads.example?x=1", "https://downloads.example/#fragment"] {
                var invalidStore = store
                invalidStore.downloadEndpoint = invalidEndpoint
                do {
                    _ = try await invalidStore.generateSignedDownloadURL(storageKey: "fixture.zip", expiresIn: 60)
                    XCTFail("Invalid public endpoint accepted")
                } catch { XCTAssertEqual(error as? ArtifactStoreError, .storageUnavailable) }
            }
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()
    }

    func testSignedURLUsesHTTPSAndBoundedExpiry() async throws {
        let client = AWSClient(credentialProvider: .static(accessKeyId: "fixture-access", secretAccessKey: "fixture-secret"))
        do {
            let s3 = S3(client: client, region: .useast1, endpoint: "https://storage.example")
            let store = S3ArtifactStore(s3: s3, bucket: "artifacts", logger: Logger(label: "fixture"))
            let url = try await store.generateSignedDownloadURL(storageKey: "acme/tool/1.0.0+build/source archive.zip", expiresIn: 60)
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(components.scheme, "https")
            XCTAssertEqual(components.host, "storage.example")
            XCTAssertEqual(components.path, "/artifacts/acme/tool/1.0.0+build/source archive.zip")
            XCTAssertEqual(components.queryItems?.first { $0.name == "X-Amz-Expires" }?.value, "60")
            XCTAssertNotNil(components.queryItems?.first { $0.name == "X-Amz-Signature" })
            XCTAssertEqual(components.queryItems?.first { $0.name == "response-cache-control" }?.value, "private, no-store")
            let virtualHost = S3(client: client, region: .useast1, endpoint: "https://storage.example", options: .s3ForceVirtualHost)
            let virtualStore = S3ArtifactStore(s3: virtualHost, bucket: "artifacts", logger: Logger(label: "fixture"))
            let virtualURL = try await virtualStore.generateSignedDownloadURL(storageKey: "fixture.zip", expiresIn: 60)
            let virtualComponents = try XCTUnwrap(URLComponents(url: virtualURL, resolvingAgainstBaseURL: false))
            XCTAssertEqual(virtualComponents.host, "artifacts.storage.example")
            XCTAssertEqual(virtualComponents.path, "/fixture.zip")
            XCTAssertEqual(virtualComponents.queryItems?.first { $0.name == "X-Amz-Expires" }?.value, "60")
            XCTAssertNotNil(virtualComponents.queryItems?.first { $0.name == "X-Amz-Signature" })
            for expiry in [0.0, 61.0, Double.nan, Double.infinity] {
                do {
                    _ = try await store.generateSignedDownloadURL(storageKey: "fixture.zip", expiresIn: expiry)
                    XCTFail("Invalid expiry accepted")
                } catch { XCTAssertEqual(error as? ArtifactStoreError, .storageUnavailable) }
            }
            for endpoint in ["http://storage.example", "https://storage.example/prefix"] {
                let invalid = S3ArtifactStore(s3: S3(client: client, region: .useast1, endpoint: endpoint), bucket: "artifacts", logger: Logger(label: "fixture"))
                do {
                    _ = try await invalid.generateSignedDownloadURL(storageKey: "fixture.zip", expiresIn: 60)
                    XCTFail("Invalid endpoint accepted")
                } catch { XCTAssertEqual(error as? ArtifactStoreError, .storageUnavailable) }
            }
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()
    }
}
