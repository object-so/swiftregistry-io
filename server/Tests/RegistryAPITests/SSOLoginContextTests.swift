import Testing
import Foundation
import RegistryCore
@testable import RegistryAPI

struct SSOLoginContextTests {
    private let origin = "https://console.fixture.invalid"
    private let verifier = String(repeating: "v", count: 43)

    @Test func onlySupportedInvitationFragmentsAreReturnDestinations() throws {
        for locale in ["ko", "en", "ja"] {
            let path = "/\(locale)/invite#token=dummy_invitation-1"
            #expect(try SSOLoginContext.validatedReturn(path) == path)
        }
        for path in ["https://attacker.invalid", "//attacker.invalid", "/ko/dashboard", "/xx/invite#token=dummy",
                     "/ko/invite?next=x#token=dummy", "/ko/invite#token=", "/ko/invite#token=a&session=b",
                     "/ko/invite#token=%2f", "/ko/invite#token=" + String(repeating: "a", count: 257)] {
            #expect(throws: (any Error).self) { try SSOLoginContext.validatedReturn(path) }
        }
        #expect(try SSOLoginContext.validatedReturn(nil) == nil)
    }

    @Test func encryptedContextBindsOrganizationProtocolAndHost() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        let path = "/ja/invite#token=dummy_invitation"
        let encrypted = try SSOLoginContext.seal(verifier: verifier, protocolName: "oidc", origin: origin,
            returnTo: path, locale: "ja", tokens: tokens, organizationID: org)
        #expect(encrypted.range(of: Data("dummy_invitation".utf8)) == nil)
        let value = try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org)
        #expect(value.version == 1)
        #expect(value.verifier == verifier)
        #expect(value.returnTo == path)
        #expect(value.locale == "ja")
        #expect(throws: (any Error).self) { try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: UUID()) }
        #expect(throws: (any Error).self) { try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: "https://app.fixture.invalid", tokens: tokens, organizationID: org) }
        #expect(throws: (any Error).self) { try SSOLoginContext.open(encrypted, protocolName: "saml", origin: origin, tokens: tokens, organizationID: org) }
        var corrupt = encrypted
        corrupt[corrupt.startIndex] ^= 1
        #expect(throws: (any Error).self) { try SSOLoginContext.open(corrupt, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org) }
    }

    @Test func legacyPayloadsDoNotInventOriginOrReturnMetadata() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        for (kind, raw) in [("oidc", verifier), ("saml", "saml")] {
            let encrypted = try tokens.sealSSO(Data(raw.utf8), organizationID: org)
            let value = try SSOLoginContext.open(encrypted, protocolName: kind, origin: origin, tokens: tokens, organizationID: org)
            #expect(value.version == 0)
            #expect(value.verifier == raw)
            #expect(value.origin == nil)
            #expect(value.returnTo == nil)
            #expect(value.locale == nil)
        }
    }

    @Test func invalidNewPayloadsCannotDowngradeToLegacy() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        for value in [SSOLoginContext(version: 2, protocolName: "oidc", origin: origin, verifier: verifier, returnTo: nil, locale: nil),
                      SSOLoginContext(version: 1, protocolName: "oidc", origin: nil, verifier: verifier, returnTo: nil, locale: nil),
                      SSOLoginContext(version: 1, protocolName: "oidc", origin: origin, verifier: verifier, returnTo: "//attacker.invalid", locale: nil),
                      SSOLoginContext(version: 1, protocolName: "oidc", origin: origin, verifier: verifier, returnTo: nil, locale: "xx")] {
            let encrypted = try tokens.sealSSO(JSONEncoder().encode(value), organizationID: org)
            #expect(throws: (any Error).self) { try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org) }
        }
    }

    @Test func localeIsAnAllowlistedPreferenceNotAnArbitraryRedirect() throws {
        #expect(try SSOLoginContext.destination(returnTo: nil, locale: nil) == "/dashboard")
        #expect(try SSOLoginContext.destination(returnTo: nil, locale: "en") == "/en/dashboard")
        #expect(try SSOLoginContext.destination(returnTo: "/ja/invite#token=dummy", locale: nil) == "/ja/invite#token=dummy")
        for value in ["", "xx", "//attacker.invalid", "../login"] {
            #expect(throws: (any Error).self) { try SSOLoginContext.destination(returnTo: nil, locale: value) }
        }
    }

    @Test func samlMarkerAndOIDCPKCECannotBeInterchanged() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        let encrypted = try SSOLoginContext.seal(verifier: "saml", protocolName: "saml", origin: origin,
            returnTo: nil, locale: nil, tokens: tokens, organizationID: org)
        #expect(try SSOLoginContext.open(encrypted, protocolName: "saml", origin: origin, tokens: tokens, organizationID: org).verifier == "saml")
        #expect(throws: (any Error).self) { try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org) }
        #expect(throws: (any Error).self) { try SSOLoginContext.seal(verifier: "wrong", protocolName: "saml", origin: origin,
            returnTo: nil, locale: nil, tokens: tokens, organizationID: org) }
    }
}
