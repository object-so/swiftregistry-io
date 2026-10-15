import XCTest
import AsyncHTTPClient
@testable import RegistryAPI

final class JFrogProxyConfigurationTests: XCTestCase {
    func testProxyGatewayRetainsPinnedDestination() throws {
        let config = try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: "http://proxy.internal:3128")
        XCTAssertEqual(config.proxy?.host, "proxy.internal")
        XCTAssertEqual(config.proxy?.port, 3128)
        XCTAssertEqual(config.dnsOverride["fixture.example"], "8.8.8.8")
    }

    func testDirectModeAndDefaultProxyPort() throws {
        for value: String? in [nil, ""] {
            XCTAssertNil(try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: value).proxy)
        }
        let config = try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: "http://fixture:fixture@[::1]/")
        XCTAssertEqual(config.proxy?.host, "::1")
        XCTAssertEqual(config.proxy?.port, 80)
        XCTAssertNotNil(config.proxy?.authorization)
    }

    func testMalformedProxyNeverFallsBackToDirect() {
        for value in ["https://proxy.internal", "http://", "http://proxy.internal/path", "http://proxy.internal?key=x", "http://proxy.internal#fragment", "http://proxy.internal:", "http://proxy.internal:/", "http://fixture:fixture@proxy.internal:", "http://[::1]:", "http://[::1]:/", "http://proxy.internal:0", "http://proxy.internal:65536", "http://proxy.internal:999999999999999999999999", " http://proxy.internal", "http://proxy.internal\n"] {
            XCTAssertThrowsError(try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: value), value)
        }
    }
}
