import Testing
import AsyncHTTPClient
@testable import RegistryAPI

struct JFrogProxyConfigurationTests {
    @Test
    func proxyGatewayRetainsPinnedDestination() throws {
        let config = try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: "http://proxy.internal:3128")
        #expect(config.proxy?.host == "proxy.internal")
        #expect(config.proxy?.port == 3128)
        #expect(config.dnsOverride["fixture.example"] == "8.8.8.8")
    }

    @Test
    func directModeAndDefaultProxyPort() throws {
        for value: String? in [nil, ""] {
            #expect(try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: value).proxy == nil)
        }
        let config = try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: "http://fixture:fixture@[::1]/")
        #expect(config.proxy?.host == "::1")
        #expect(config.proxy?.port == 80)
        #expect(config.proxy?.authorization != nil)
    }

    @Test
    func malformedProxyNeverFallsBackToDirect() {
        for value in ["https://proxy.internal", "http://", "http://proxy.internal/path", "http://proxy.internal?key=x", "http://proxy.internal#fragment", "http://proxy.internal:", "http://proxy.internal:/", "http://fixture:fixture@proxy.internal:", "http://[::1]:", "http://[::1]:/", "http://proxy.internal:0", "http://proxy.internal:65536", "http://proxy.internal:999999999999999999999999", " http://proxy.internal", "http://proxy.internal\n"] {
            #expect(throws: (any Error).self, "\(value)") { try JFrogConnectionProbe.connectionConfiguration(host: "fixture.example", address: "8.8.8.8", proxyURL: value) }
        }
    }
}
