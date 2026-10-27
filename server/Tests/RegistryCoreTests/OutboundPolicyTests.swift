import Testing
@testable import RegistryCore

struct OutboundPolicyTests {
    @Test func noOutboundConfigurationFailsClosed() {
        for value in [nil, "", "0", "false", " FALSE "] as [String?] {
            #expect(!OutboundPolicy.noOutbound(value))
        }
        for value in ["1", "true", " TRUE ", "enabled", "flase"] {
            #expect(OutboundPolicy.noOutbound(value))
        }
    }
}
