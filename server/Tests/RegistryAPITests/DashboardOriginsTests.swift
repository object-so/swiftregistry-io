import Foundation
import XCTest
@testable import RegistryAPI

final class DashboardOriginsTests: XCTestCase {
    func testLegacyReadsOfOrganizationResourcesAreNotAllowed() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        let org = "/api/orgs/\(UUID())"
        for method in ["GET", "HEAD"] {
            for path in ["/api/orgs", org, "\(org)/members", "\(org)/audit", "\(org)/tokens", "\(org)/sso",
                         "\(org)/billing/authorize", "/api/tokens", "/api/auth/me/", "/api/auth/me/x"] {
                XCTAssertFalse(origins.allowsLegacyRequest(method: method, path: path, now: deadline.addingTimeInterval(-1)), "\(method) \(path)")
            }
        }
    }

    private let primary = URL(string: "https://console.fixture.invalid")!
    private let legacy = URL(string: "https://app.fixture.invalid")!
    private let deadline = Date(timeIntervalSince1970: 2_000_000_000)

    func testConfiguredPrimaryDoesNotDeriveAnOriginFromRequestHeaders() throws {
        let origins = try DashboardOrigins(primary: primary)
        XCTAssertEqual(try origins.select(host: "attacker.invalid"), primary)
        XCTAssertEqual(try origins.select(host: nil), primary)
    }

    func testLegacySelectionRequiresExactAuthorityAndAnActiveWindow() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        let before = deadline.addingTimeInterval(-1)
        XCTAssertEqual(try origins.select(host: "CONSOLE.fixture.invalid:443", now: before), primary)
        XCTAssertEqual(try origins.select(host: "app.fixture.invalid", now: before), legacy)
        XCTAssertTrue(origins.usesLegacyHostname(host: "app.fixture.invalid:444"))
        XCTAssertFalse(origins.usesLegacyHostname(host: "app.fixture.invalid.attacker.invalid"))
        for host in ["attacker.invalid", "app.fixture.invalid.attacker.invalid", "app.fixture.invalid:444", "app.fixture.invalid/path", "user@app.fixture.invalid", "app.fixture.invalid\r\nX: value"] {
            XCTAssertThrowsError(try origins.select(host: host, now: before), host)
        }
        XCTAssertThrowsError(try origins.select(host: nil, now: before))
        XCTAssertThrowsError(try origins.select(host: "app.fixture.invalid", now: deadline))
        XCTAssertEqual(try origins.select(host: "console.fixture.invalid", now: deadline), primary)
    }

    func testLegacyRegistrationIsDeniedWithoutDisablingPrimaryRegistration() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        XCTAssertThrowsError(try origins.select(host: "app.fixture.invalid", registering: true, now: deadline.addingTimeInterval(-1)))
        XCTAssertEqual(try origins.select(host: "console.fixture.invalid", registering: true, now: deadline), primary)
    }

    func testLegacyConfigurationRequiresBothADeadlineAndADifferentRPHost() throws {
        XCTAssertThrowsError(try DashboardOrigins(primary: primary, legacy: legacy))
        XCTAssertThrowsError(try DashboardOrigins(primary: primary, legacyUntil: deadline))
        XCTAssertThrowsError(try DashboardOrigins(primary: primary, legacy: URL(string: "https://console.fixture.invalid:444")!, legacyUntil: deadline))
        XCTAssertThrowsError(try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: Date(timeIntervalSince1970: .infinity)))
        XCTAssertEqual(try DashboardOrigins.parseDeadline("2030-01-01T00:00:00Z").timeIntervalSince1970, 1_893_456_000)
        for value in ["2030-02-31T00:00:00Z", "2030-01-01T00:00:00.000Z", "2030-01-01T09:00:00+09:00"] {
            XCTAssertThrowsError(try DashboardOrigins.parseDeadline(value))
        }
    }

    func testLegacyAPIRoutesAreLimitedToRecoveryAndExistingCallbacks() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        let now = deadline.addingTimeInterval(-1)
        XCTAssertTrue(origins.isLegacyOrigin("https://APP.fixture.invalid:443"))
        XCTAssertFalse(origins.isLegacyOrigin("https://app.fixture.invalid.attacker.invalid"))
        XCTAssertTrue(origins.allowsLegacyOrigin(nil, path: "/api/auth/login"))
        XCTAssertFalse(origins.allowsLegacyOrigin("https://console.fixture.invalid", path: "/api/auth/login"))
        XCTAssertTrue(origins.allowsLegacyOrigin("https://idp.fixture.invalid", path: "/api/sso/saml/acs"))
        for path in ["/api/auth/csrf", "/api/auth/me", "/api/auth/capabilities", "/api/auth/email-verification", "/api/sso/callback"] {
            XCTAssertTrue(origins.allowsLegacyRequest(method: "GET", path: path, now: now), path)
            XCTAssertTrue(origins.allowsLegacyRequest(method: "HEAD", path: path, now: now), path)
        }
        for path in ["/api/auth/login", "/api/auth/login/totp", "/api/auth/passkey/options", "/api/auth/passkey", "/api/auth/logout", "/api/auth/password-reset/request", "/api/auth/password-reset/confirm", "/api/auth/email-verification/request", "/api/auth/email-verification/confirm", "/api/invitations/accept", "/api/sso/saml/acs", "/api/orgs/00000000-0000-4000-8000-000000000001/billing/authorize"] {
            XCTAssertTrue(origins.allowsLegacyRequest(method: "POST", path: path, now: now), path)
            XCTAssertTrue(origins.allowsLegacyRequest(method: "OPTIONS", path: path, now: now), path)
        }
        for path in ["/api/account/passkeys/options", "/api/auth/signup", "/api/orgs", "/api/tokens", "/api/orgs/not-a-uuid/billing/authorize", "/api/orgs/00000000-0000-4000-8000-000000000001/billing/cancel"] {
            XCTAssertFalse(origins.allowsLegacyRequest(method: "POST", path: path, now: now), path)
            XCTAssertFalse(origins.allowsLegacyRequest(method: "OPTIONS", path: path, now: now), path)
        }
        XCTAssertFalse(origins.allowsLegacyRequest(method: "DELETE", path: "/api/auth/logout", now: now))
    }

    func testEveryLegacyAPIRouteClosesAtTheDeadline() throws {
        let origins = try DashboardOrigins(primary: primary, legacy: legacy, legacyUntil: deadline)
        for (method, path) in [("GET", "/api/auth/me"), ("POST", "/api/auth/login"), ("POST", "/api/auth/password-reset/confirm"), ("POST", "/api/sso/saml/acs"), ("OPTIONS", "/api/auth/login")] {
            XCTAssertFalse(origins.allowsLegacyRequest(method: method, path: path, now: deadline), path)
        }
    }
}
