import XCTVapor
import SotoCore
import SotoS3
@testable import RegistryAPI

final class S3SignedDownloadURLTests: XCTestCase {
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
