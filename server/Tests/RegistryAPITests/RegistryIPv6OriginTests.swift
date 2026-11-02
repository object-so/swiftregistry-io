import XCTest
@testable import RegistryAPI

final class RegistryIPv6OriginTests: XCTestCase {
    func testBracketedIPv6OriginAndHostHeaderPreserveAuthority() throws {
        for host in ["[::1]", "[::1]:3100", "[2001:db8::1]:443"] {
            XCTAssertTrue(RegistryURLBuilder.isSafeHost(host), host)
        }
        XCTAssertEqual(try RegistryBaseURL.validated("http://[::1]:3100/"), "http://[::1]:3100")
    }

    func testDevelopmentRecoveryAndMailpitAcceptOnlyLoopbackIPv6() throws {
        let links = try AccountActionLinks(appOrigin: "http://[::1]:3100", production: false)
        XCTAssertEqual(try links.url(purpose: .passwordReset, locale: "en", token: "fixture-token").absoluteString,
                       "http://[::1]:3100/en/reset-password#token=fixture-token")
        XCTAssertNoThrow(try MailpitSender(baseURL: "http://[::1]:8025", from: "fixture@example.test", environment: .testing))
        XCTAssertThrowsError(try AccountActionLinks(appOrigin: "http://[2001:db8::1]", production: false))
        XCTAssertThrowsError(try AccountActionLinks(appOrigin: "http://[::1]", production: true))
        XCTAssertThrowsError(try MailpitSender(baseURL: "http://[2001:db8::1]", from: "fixture@example.test", environment: .testing))
        XCTAssertThrowsError(try MailpitSender(baseURL: "http://[::1]", from: "fixture@example.test", environment: .production))
    }

    func testMalformedIPv6CannotInjectAuthorityOrHeaders() {
        for host in ["::1", "[::1", "[::gg]", "[127.0.0.1]", "[::1]evil", "[::1]:", "[::1]:0",
                     "[::1]:65536", "[::1]:443:80", "[::1]@evil.test", "[::1]\r\nX-Test:x", "[fe80::1%eth0]"] {
            XCTAssertFalse(RegistryURLBuilder.isSafeHost(host), host)
        }
    }
}
