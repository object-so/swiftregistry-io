@testable import RegistryAPI
import XCTest

final class OperatorOriginTests: XCTestCase {
    func testOnlyConfiguredHostAndOriginAreAccepted() throws {
        let value = try OperatorOrigin("https://ADMIN.example.com:443/", production: true)
        XCTAssertEqual(value.origin, "https://admin.example.com")
        XCTAssertEqual(value.relyingPartyID, "admin.example.com")
        XCTAssertTrue(value.allows(hosts: ["ADMIN.example.com"], origins: [value.origin], requiresOrigin: true))
        XCTAssertTrue(value.allows(hosts: ["admin.example.com:443"], origins: [], requiresOrigin: false))
        for hosts in [[], ["console.example.com"], ["admin.example.com", "admin.example.com"],
                      ["admin.example.com:444"], ["admin.example.com,evil.example.com"], [" admin.example.com"]] {
            XCTAssertFalse(value.allows(hosts: hosts, origins: [value.origin], requiresOrigin: true))
        }
        for origins in [[], ["null"], ["https://console.example.com"], [value.origin, value.origin]] {
            XCTAssertFalse(value.allows(hosts: [value.authority], origins: origins, requiresOrigin: true))
        }
    }

    func testConfigurationRejectsInsecureRemoteAndNonOriginURLs() throws {
        for raw in ["http://admin.example.com", "https://user@admin.example.com", "https://admin.example.com/path",
                    "https://admin.example.com?token=value", "https://admin.example.com#fragment"] {
            XCTAssertThrowsError(try OperatorOrigin(raw, production: true))
        }
        XCTAssertThrowsError(try OperatorOrigin("http://admin.example.com", production: false))
        let local = try OperatorOrigin("http://localhost:3100", production: false)
        XCTAssertTrue(local.allows(hosts: ["localhost:3100"], origins: ["http://localhost:3100"], requiresOrigin: true))
        XCTAssertFalse(local.allows(hosts: ["localhost"], origins: [local.origin], requiresOrigin: true))
    }
}
