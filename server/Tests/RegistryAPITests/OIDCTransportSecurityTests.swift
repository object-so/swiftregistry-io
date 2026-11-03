import XCTest
@testable import RegistryAPI
import RegistryCore

final class OIDCTransportSecurityTests: XCTestCase {
    func testOIDCRejectsAnyNonPublicResolvedAddressBeforeRequest() async throws {
        for addresses in [[], ["127.0.0.1"], ["10.0.0.1"], ["169.254.169.254"], ["0.0.0.0"], ["::1"], ["::"], ["fe80::1"], ["fc00::1"], ["93.184.216.34", "192.168.1.1"], ["::ffff:127.0.0.1"]] {
            let transport = OIDCTransport.live(allowedAuthorities: ["idp.example.com:443"], resolve: { _, _ in addresses })
            for path in ["discovery", "token", "jwks"] {
                do {
                    _ = try await transport.send("https://idp.example.com/" + path, path == "token" ? ["code": "fixture"] : nil, nil)
                    XCTFail("Non-public DNS response must be rejected before HTTP")
                } catch OIDCFailure.invalidURL {}
            }
        }
        let address = try await OIDCTransport.publicAddress(host: "idp.example.com", resolve: { _, _ in ["93.184.216.34"] })
        XCTAssertEqual(address, "93.184.216.34")
    }
}
