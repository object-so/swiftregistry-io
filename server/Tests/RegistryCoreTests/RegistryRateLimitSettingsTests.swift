import Testing
@testable import RegistryCore

@Suite struct RegistryRateLimitSettingsTests {
    @Test func defaultsAndOverrides() {
        #expect(RegistryRateLimitSettings.resolved { _ in nil } == RegistryRateLimitSettings())
        let values = ["REGISTRY_RATE_LIMIT_ANONYMOUS": "2", "REGISTRY_RATE_LIMIT_AUTHENTICATED": "20", "REGISTRY_RATE_LIMIT_WINDOW_SECONDS": "5"]
        #expect(RegistryRateLimitSettings.resolved { values[$0] } == RegistryRateLimitSettings(anonymous: 2, authenticated: 20, windowSeconds: 5))
    }

    @Test func invalidSettingsCannotDisableLimits() {
        for value in ["", "0", "-1", "NaN", "inf", "1000001", "9223372036854775808"] {
            #expect(RegistryRateLimitSettings.resolved { _ in value } == RegistryRateLimitSettings())
        }
        #expect(RegistryRateLimitSettings.resolved { $0 == "REGISTRY_RATE_LIMIT_WINDOW_SECONDS" ? "86401" : nil } == RegistryRateLimitSettings())
    }
}
