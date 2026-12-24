@testable import RegistryAPI
import Testing

struct OperatorOriginTests {
    @Test
    func onlyConfiguredHostAndOriginAreAccepted() throws {
        let value = try OperatorOrigin("https://ADMIN.example.com:443/", production: true)
        #expect(value.origin == "https://admin.example.com")
        #expect(value.relyingPartyID == "admin.example.com")
        #expect(value.allows(hosts: ["ADMIN.example.com"], origins: [value.origin], requiresOrigin: true))
        #expect(value.allows(hosts: ["admin.example.com:443"], origins: [], requiresOrigin: false))
        for hosts in [[], ["console.example.com"], ["admin.example.com", "admin.example.com"],
                      ["admin.example.com:444"], ["admin.example.com,evil.example.com"], [" admin.example.com"]] {
            #expect(!value.allows(hosts: hosts, origins: [value.origin], requiresOrigin: true))
        }
        for origins in [[], ["null"], ["https://console.example.com"], [value.origin, value.origin]] {
            #expect(!value.allows(hosts: [value.authority], origins: origins, requiresOrigin: true))
        }
    }

    @Test
    func configurationRejectsInsecureRemoteAndNonOriginURLs() throws {
        for raw in ["http://admin.example.com", "https://user@admin.example.com", "https://admin.example.com/path",
                    "https://admin.example.com?token=value", "https://admin.example.com#fragment"] {
            #expect(throws: (any Error).self) { try OperatorOrigin(raw, production: true) }
        }
        #expect(throws: (any Error).self) { try OperatorOrigin("http://admin.example.com", production: false) }
        let local = try OperatorOrigin("http://localhost:3100", production: false)
        #expect(local.allows(hosts: ["localhost:3100"], origins: ["http://localhost:3100"], requiresOrigin: true))
        #expect(!local.allows(hosts: ["localhost"], origins: [local.origin], requiresOrigin: true))
    }
}
