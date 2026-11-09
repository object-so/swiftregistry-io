import XCTest
import Foundation
import RegistryCore
@testable import RegistryAPI

final class SSOLoginContextTests: XCTestCase {
    private let origin = "https://console.fixture.invalid"
    private let verifier = String(repeating: "v", count: 43)

    func testOnlySupportedInvitationFragmentsAreReturnDestinations() throws {
        for locale in ["ko", "en", "ja"] {
            let path = "/\(locale)/invite#token=dummy_invitation-1"
            XCTAssertEqual(try SSOLoginContext.validatedReturn(path), path)
        }
        for path in ["https://attacker.invalid", "//attacker.invalid", "/ko/dashboard", "/xx/invite#token=dummy",
                     "/ko/invite?next=x#token=dummy", "/ko/invite#token=", "/ko/invite#token=a&session=b",
                     "/ko/invite#token=%2f", "/ko/invite#token=" + String(repeating: "a", count: 257)] {
            XCTAssertThrowsError(try SSOLoginContext.validatedReturn(path))
        }
        XCTAssertNil(try SSOLoginContext.validatedReturn(nil))
    }

    func testEncryptedContextBindsOrganizationProtocolAndHost() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        let path = "/ja/invite#token=dummy_invitation"
        let encrypted = try SSOLoginContext.seal(verifier: verifier, protocolName: "oidc", origin: origin,
            returnTo: path, locale: "ja", tokens: tokens, organizationID: org)
        XCTAssertNil(encrypted.range(of: Data("dummy_invitation".utf8)))
        let value = try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org)
        XCTAssertEqual(value.version, 1)
        XCTAssertEqual(value.verifier, verifier)
        XCTAssertEqual(value.returnTo, path)
        XCTAssertEqual(value.locale, "ja")
        XCTAssertThrowsError(try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: UUID()))
        XCTAssertThrowsError(try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: "https://app.fixture.invalid", tokens: tokens, organizationID: org))
        XCTAssertThrowsError(try SSOLoginContext.open(encrypted, protocolName: "saml", origin: origin, tokens: tokens, organizationID: org))
        var corrupt = encrypted
        corrupt[corrupt.startIndex] ^= 1
        XCTAssertThrowsError(try SSOLoginContext.open(corrupt, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org))
    }

    func testLegacyPayloadsDoNotInventOriginOrReturnMetadata() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        for (kind, raw) in [("oidc", verifier), ("saml", "saml")] {
            let encrypted = try tokens.sealSSO(Data(raw.utf8), organizationID: org)
            let value = try SSOLoginContext.open(encrypted, protocolName: kind, origin: origin, tokens: tokens, organizationID: org)
            XCTAssertEqual(value.version, 0)
            XCTAssertEqual(value.verifier, raw)
            XCTAssertNil(value.origin)
            XCTAssertNil(value.returnTo)
            XCTAssertNil(value.locale)
        }
    }

    func testInvalidNewPayloadsCannotDowngradeToLegacy() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        for value in [SSOLoginContext(version: 2, protocolName: "oidc", origin: origin, verifier: verifier, returnTo: nil, locale: nil),
                      SSOLoginContext(version: 1, protocolName: "oidc", origin: nil, verifier: verifier, returnTo: nil, locale: nil),
                      SSOLoginContext(version: 1, protocolName: "oidc", origin: origin, verifier: verifier, returnTo: "//attacker.invalid", locale: nil),
                      SSOLoginContext(version: 1, protocolName: "oidc", origin: origin, verifier: verifier, returnTo: nil, locale: "xx")] {
            let encrypted = try tokens.sealSSO(JSONEncoder().encode(value), organizationID: org)
            XCTAssertThrowsError(try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org))
        }
    }

    func testLocaleIsAnAllowlistedPreferenceNotAnArbitraryRedirect() throws {
        XCTAssertEqual(try SSOLoginContext.destination(returnTo: nil, locale: nil), "/dashboard")
        XCTAssertEqual(try SSOLoginContext.destination(returnTo: nil, locale: "en"), "/en/dashboard")
        XCTAssertEqual(try SSOLoginContext.destination(returnTo: "/ja/invite#token=dummy", locale: nil), "/ja/invite#token=dummy")
        for value in ["", "xx", "//attacker.invalid", "../login"] {
            XCTAssertThrowsError(try SSOLoginContext.destination(returnTo: nil, locale: value))
        }
    }

    func testSAMLMarkerAndOIDCPKCECannotBeInterchanged() throws {
        let tokens = try TokenHasher(pepper: "context-fixture"), org = UUID()
        let encrypted = try SSOLoginContext.seal(verifier: "saml", protocolName: "saml", origin: origin,
            returnTo: nil, locale: nil, tokens: tokens, organizationID: org)
        XCTAssertEqual(try SSOLoginContext.open(encrypted, protocolName: "saml", origin: origin, tokens: tokens, organizationID: org).verifier, "saml")
        XCTAssertThrowsError(try SSOLoginContext.open(encrypted, protocolName: "oidc", origin: origin, tokens: tokens, organizationID: org))
        XCTAssertThrowsError(try SSOLoginContext.seal(verifier: "wrong", protocolName: "saml", origin: origin,
            returnTo: nil, locale: nil, tokens: tokens, organizationID: org))
    }
}
