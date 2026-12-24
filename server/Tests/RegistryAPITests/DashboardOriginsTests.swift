import Foundation
import Testing
@testable import RegistryAPI

struct DashboardOriginsTests {
    @Test
    func legacyReadsOfOrganizationResourcesAreNotAllowed() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        let org = "/api/orgs/\(UUID())"
        for method in ["GET", "HEAD"] {
            for path in ["/api/orgs", org, "\(org)/members", "\(org)/audit", "\(org)/tokens", "\(org)/sso",
                         "\(org)/billing/authorize", "/api/tokens", "/api/auth/me/", "/api/auth/me/x"] {
                #expect(!origins.allowsLegacyRequest(method: method, path: path, now: deadline.addingTimeInterval(-1)), "\(method) \(path)")
            }
        }
    }

    private let primary = URL(string: "https://console.fixture.invalid")!
    private let legacy = URL(string: "https://app.fixture.invalid")!
    private let deadline = Date(timeIntervalSince1970: 2_000_000_000)

    @Test
    func configuredPrimaryDoesNotDeriveAnOriginFromRequestHeaders() throws {
        let origins = try DashboardOrigins(primary: primary)
        #expect(try origins.select(host: "attacker.invalid") == primary)
        #expect(try origins.select(host: nil) == primary)
    }

    @Test
    func legacySelectionRequiresExactAuthorityAndAnActiveWindow() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        let before = deadline.addingTimeInterval(-1)
        #expect(try origins.select(host: "CONSOLE.fixture.invalid:443", now: before) == primary)
        #expect(try origins.select(host: "app.fixture.invalid", now: before) == legacy)
        #expect(origins.usesLegacyHostname(host: "app.fixture.invalid:444"))
        #expect(!origins.usesLegacyHostname(host: "app.fixture.invalid.attacker.invalid"))
        for host in ["attacker.invalid", "app.fixture.invalid.attacker.invalid", "app.fixture.invalid:444", "app.fixture.invalid/path", "user@app.fixture.invalid", "app.fixture.invalid\r\nX: value"] {
            #expect(throws: (any Error).self, "\(host)") { try origins.select(host: host, now: before) }
        }
        #expect(throws: (any Error).self) { try origins.select(host: nil, now: before) }
        #expect(throws: (any Error).self) { try origins.select(host: "app.fixture.invalid", now: deadline) }
        #expect(try origins.select(host: "console.fixture.invalid", now: deadline) == primary)
    }

    @Test
    func legacyRegistrationIsDeniedWithoutDisablingPrimaryRegistration() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        #expect(throws: (any Error).self) { try origins.select(host: "app.fixture.invalid", registering: true, now: deadline.addingTimeInterval(-1)) }
        #expect(try origins.select(host: "console.fixture.invalid", registering: true, now: deadline) == primary)
    }

    @Test
    func legacyConfigurationRequiresBothADeadlineAndADifferentRPHost() throws {
        #expect(throws: (any Error).self) { try DashboardOrigins(primary: primary, legacy: legacy) }
        #expect(throws: (any Error).self) { try DashboardOrigins(primary: primary, legacyUntil: deadline) }
        #expect(throws: (any Error).self) { try DashboardOrigins(primary: primary, legacy: URL(string: "https://console.fixture.invalid:444")!, legacyUntil: deadline) }
        #expect(throws: (any Error).self) { try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: Date(timeIntervalSince1970: .infinity)) }
        #expect(try DashboardOrigins.parseDeadline("2030-01-01T00:00:00Z").timeIntervalSince1970 == 1_893_456_000)
        for value in ["2030-02-31T00:00:00Z", "2030-01-01T00:00:00.000Z", "2030-01-01T09:00:00+09:00"] {
            #expect(throws: (any Error).self) { try DashboardOrigins.parseDeadline(value) }
        }
    }

    @Test
    func legacyAPIRoutesAreLimitedToRecoveryAndExistingCallbacks() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        let now = deadline.addingTimeInterval(-1)
        #expect(origins.isLegacyOrigin("https://APP.fixture.invalid:443"))
        #expect(!origins.isLegacyOrigin("https://app.fixture.invalid.attacker.invalid"))
        #expect(origins.allowsLegacyOrigin(nil, path: "/api/auth/login"))
        #expect(!origins.allowsLegacyOrigin("https://console.fixture.invalid", path: "/api/auth/login"))
        #expect(origins.allowsLegacyOrigin("https://idp.fixture.invalid", path: "/api/sso/saml/acs"))
        for path in ["/api/auth/csrf", "/api/auth/me", "/api/auth/capabilities", "/api/auth/email-verification", "/api/sso/callback"] {
            #expect(origins.allowsLegacyRequest(method: "GET", path: path, now: now), "\(path)")
            #expect(origins.allowsLegacyRequest(method: "HEAD", path: path, now: now), "\(path)")
        }
        for path in ["/api/auth/login", "/api/auth/login/totp", "/api/auth/passkey/options", "/api/auth/passkey", "/api/auth/logout", "/api/auth/password-reset/request", "/api/auth/password-reset/confirm", "/api/auth/email-verification/request", "/api/auth/email-verification/confirm", "/api/invitations/accept", "/api/sso/saml/acs", "/api/orgs/00000000-0000-4000-8000-000000000001/billing/authorize"] {
            #expect(origins.allowsLegacyRequest(method: "POST", path: path, now: now), "\(path)")
            #expect(origins.allowsLegacyRequest(method: "OPTIONS", path: path, now: now), "\(path)")
        }
        for path in ["/api/account/passkeys/options", "/api/auth/signup", "/api/orgs", "/api/tokens", "/api/orgs/not-a-uuid/billing/authorize", "/api/orgs/00000000-0000-4000-8000-000000000001/billing/cancel"] {
            #expect(!origins.allowsLegacyRequest(method: "POST", path: path, now: now), "\(path)")
            #expect(!origins.allowsLegacyRequest(method: "OPTIONS", path: path, now: now), "\(path)")
        }
        #expect(!origins.allowsLegacyRequest(method: "DELETE", path: "/api/auth/logout", now: now))
    }

    @Test
    func everyLegacyAPIRouteClosesAtTheDeadline() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        for (method, path) in [("GET", "/api/auth/me"), ("POST", "/api/auth/login"), ("POST", "/api/auth/password-reset/confirm"), ("POST", "/api/sso/saml/acs"), ("OPTIONS", "/api/auth/login")] {
            #expect(!origins.allowsLegacyRequest(method: method, path: path, now: deadline), "\(path)")
        }
    }
}
