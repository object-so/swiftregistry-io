import XCTVapor
import NIOCore
@testable import RegistryAPI
import RegistryCore

final class WebhookTransportTests: XCTestCase {
    func testRejectsLiteralPrivateAddressesAndPrivateDNSWithoutSending() async throws {
        for url in ["https://127.0.0.1/hook", "https://10.2.3.4/hook", "https://169.254.1.2/hook", "https://[::1]/hook", "https://[::ffff:127.0.0.1]/hook", "http://example.com/hook"] {
            XCTAssertFalse(HTTPWebhookSender.validURL(url), url)
        }
        let sender = HTTPWebhookSender(resolve: { _, _ in ["10.0.0.2"] }, request: { _, _, _, _, _, _, _, _ in
            XCTFail("A private DNS result must not reach the connector"); return 200
        })
        do {
            _ = try await sender.send(url: "https://private.example.com/hook", event: "release.published", body: Data(), secret: Data(), deliveryID: UUID())
            XCTFail("Private DNS must be blocked")
        } catch { XCTAssertTrue(error is WebhookError) }
    }
    func testMixedDNSIsRejectedAndPublicIPIsPinned() async throws {
        let mixed = HTTPWebhookSender(resolve: { _, _ in ["8.8.8.8", "169.254.0.1"] }, request: { _, _, _, _, _, _, _, _ in XCTFail("Mixed DNS must fail closed"); return 200 })
        do { _ = try await mixed.send(url: "https://example.com/hook", event: "release.published", body: Data(), secret: Data(), deliveryID: UUID()); XCTFail("Expected rejection") } catch {}
        let sender = HTTPWebhookSender(resolve: { _, _ in ["8.8.8.8"] }, request: { url, host, address, event, body, secret, _, deadline in
            XCTAssertEqual(url, "https://example.com/hook"); XCTAssertEqual(host, "example.com"); XCTAssertEqual(address, "8.8.8.8")
            XCTAssertEqual(event, "release.published"); XCTAssertEqual(body, Data("{}".utf8)); XCTAssertEqual(secret, Data("fixture".utf8))
            _ = deadline // Transport receives the single DNS + connection deadline.
            return 204
        })
        let status = try await sender.send(url: "https://example.com/hook", event: "release.published", body: Data("{}".utf8), secret: Data("fixture".utf8), deliveryID: UUID())
        XCTAssertEqual(status, 204)
        let config = try JFrogConnectionProbe.connectionConfiguration(host: "example.com", address: "8.8.8.8", proxyURL: nil)
        XCTAssertEqual(config.dnsOverride["example.com"], "8.8.8.8")
        XCTAssertNil(config.proxy)
    }
}
