import Foundation
import Testing
@testable import RegistryAPI

struct RegistryIPv6OriginTests {
    @Test func bracketedIPv6OriginAndHostHeaderPreserveAuthority() throws {
        for host in ["[::1]", "[::1]:3100", "[2001:db8::1]:443"] {
            #expect(RegistryURLBuilder.isSafeHost(host), "\(host)")
        }
        #expect(try RegistryBaseURL.validated("http://[::1]:3100/") == "http://[::1]:3100")
    }

    @Test func developmentRecoveryAndMailpitAcceptOnlyLoopbackIPv6() throws {
        let links = try AccountActionLinks(appOrigin: "http://[::1]:3100", production: false)
        #expect(try links.url(purpose: .passwordReset, locale: "en", token: "fixture-token").absoluteString
                       == "http://[::1]:3100/en/reset-password#token=fixture-token")
        #expect(throws: Never.self) { try MailpitSender(baseURL: "http://[::1]:8025", from: "fixture@example.test", environment: .testing) }
        #expect(throws: (any Error).self) { try AccountActionLinks(appOrigin: "http://[2001:db8::1]", production: false) }
        #expect(throws: (any Error).self) { try AccountActionLinks(appOrigin: "http://[::1]", production: true) }
        #expect(throws: (any Error).self) { try MailpitSender(baseURL: "http://[2001:db8::1]", from: "fixture@example.test", environment: .testing) }
        #expect(throws: (any Error).self) { try MailpitSender(baseURL: "http://[::1]", from: "fixture@example.test", environment: .production) }
    }

    @Test func malformedIPv6CannotInjectAuthorityOrHeaders() {
        for host in ["::1", "[::1", "[::gg]", "[127.0.0.1]", "[::1]evil", "[::1]:", "[::1]:0",
                     "[::1]:65536", "[::1]:443:80", "[::1]@evil.test", "[::1]\r\nX-Test:x", "[fe80::1%eth0]"] {
            #expect(!RegistryURLBuilder.isSafeHost(host), "\(host)")
        }
    }
}
