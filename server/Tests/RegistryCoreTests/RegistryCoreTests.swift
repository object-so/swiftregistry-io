import Foundation
import Testing
@testable import RegistryCore

struct RegistryCoreTests {
    @Test
    func versionIsNonEmpty() {
        #expect(!SwiftRegistry.version.isEmpty)
    }

    @Test
    func healthResponseDefaults() {
        let health = HealthResponse()
        #expect(health.status == "ok")
        #expect(health.version == SwiftRegistry.version)
    }

    @Test
    func readyResponseRoundTrips() throws {
        let ready = ReadyResponse(status: "ready", checks: ["database": "ok"])
        let data = try JSONEncoder().encode(ready)
        let decoded = try JSONDecoder().decode(ReadyResponse.self, from: data)
        #expect(decoded == ready)
    }
}
