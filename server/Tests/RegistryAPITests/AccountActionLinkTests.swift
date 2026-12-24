import Foundation
import Testing
import RegistryCore
@testable import RegistryAPI

struct AccountActionLinkTests {
    @Test
    func linksUseTrustedOriginFixedLocalePathAndFragmentOnly() throws {
        let links = try AccountActionLinks(appOrigin: "https://app.example.com/")
        let token = try TokenHasher(pepper: "link-fixture-pepper").generate().plaintext
        for locale in ["ko", "en", "ja"] {
            for purpose in AccountActionPurpose.allCases {
                let url = try links.url(purpose: purpose, locale: locale, token: token)
                #expect(url.host == "app.example.com")
                #expect(url.scheme == "https")
                #expect(url.path == "/" + locale + (purpose == .passwordReset ? "/reset-password" : "/verify-email"))
                #expect(url.query == nil)
                #expect(url.user == nil)
                #expect(url.password == nil)
                #expect(url.fragment == "token=" + token)
                #expect(!url.path.contains(token))
            }
        }
    }

    @Test
    func invalidOriginsAndNonLoopbackHTTPAreRejectedWithoutEcho() throws {
        let secret = "synthetic-link-secret"
        for raw in ["", "//app.example.com", "javascript:alert(1)", "https://user:" + secret + "@app.example.com",
                    "https://app.example.com/path", "https://app.example.com?token=" + secret,
                    "https://app.example.com#" + secret, "https://app.example.com:99999",
                    "http://app.example.com", "http://localhost", "http://127.0.0.1:3100"] {
            let thrown = #expect(throws: (any Error).self) { try AccountActionLinks(appOrigin: raw) }
            if let error = thrown {
                #expect(!String(describing: error).contains(secret))
                if !raw.isEmpty { #expect(!String(describing: error).contains(raw), "Errors must not echo raw configuration") }
            }
        }
        for raw in ["http://app.example.com", "http://localhost.evil.example", "http://192.0.2.1"] {
            #expect(throws: (any Error).self) { try AccountActionLinks(appOrigin: raw, production: false) }
        }
        for raw in ["http://localhost:3100", "http://127.0.0.1:3100"] {
            _ = try AccountActionLinks(appOrigin: raw, production: false)
        }
    }

    @Test
    func localeAndTokenCannotInjectPathQueryOrFragmentParameters() throws {
        let links = try AccountActionLinks(appOrigin: "https://app.example.com")
        for locale in ["", "fr", "../en", "en?redirect=evil", "ko/../ja", "en#token=x"] {
            #expect(throws: (any Error).self) { try links.url(purpose: .passwordReset, locale: locale, token: "fixture-token") }
        }
        for token in ["", "x&redirect=evil", "x#y", "x?y", "x/y", "x\r\nsecret", String(repeating: "x", count: 257)] {
            #expect(throws: (any Error).self) { try links.url(purpose: .passwordReset, locale: "en", token: token) }
        }
    }

    @Test
    func sensitiveMessageDescriptionsAreRedacted() throws {
        let message = AccountActionMessage(recipient: "recipient@example.com", purpose: .passwordReset, locale: "en",
            link: URL(string: "https://app.example.com/en/reset-password#token=synthetic-message-secret")!)
        for text in [String(describing: message), String(reflecting: message)] {
            #expect(!text.contains("recipient@example.com"))
            #expect(!text.contains("synthetic-message-secret"))
            #expect(!text.contains("https://"))
        }
    }
}
