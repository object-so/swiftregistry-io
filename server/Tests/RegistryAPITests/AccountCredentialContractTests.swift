import XCTVapor
import RegistryCore
@testable import RegistryAPI

final class AccountCredentialContractTests: XCTestCase {
    func testWireIntentSeparatesProviderAndOwnedCredentialTargets() throws {
        let id = UUID(), intent = UUID()
        let cases: [(AccountCredentialController.Kind, String?, AccountCredentialAction)] = [
            (.link, "github", .link(.github)), (.link, "google", .link(.google)),
            (.unlink, id.uuidString, .unlink(id)), (.removePasskey, id.uuidString, .removePasskey(id)),
            (.setPassword, nil, .setPassword), (.removePassword, nil, .removePassword), (.registerPasskey, nil, .registerPasskey),
        ]
        for (kind, target, action) in cases {
            for locale in ["ko", "en", "ja"] {
                XCTAssertEqual(try AccountCredentialController.Intent(id: intent, kind: kind, target: target, locale: locale).action(), action)
            }
        }
        for (kind, target) in [(AccountCredentialController.Kind.link, id.uuidString), (.unlink, "github"),
                               (.removePasskey, "google"), (.setPassword, "extra"), (.removePassword, "extra"),
                               (.registerPasskey, "extra"), (.link, "GitHub")] {
            XCTAssertThrowsError(try AccountCredentialController.Intent(id: intent, kind: kind, target: target, locale: "ko").action())
        }
        XCTAssertThrowsError(try AccountCredentialController.Intent(id: intent, kind: .setPassword, target: nil, locale: "../en").action())
    }

    func testActionCookiesAreHostOnlyHttpOnlyAndBounded() {
        let now = Date(), expires = now.addingTimeInterval(300)
        for production in [false, true] {
            let value = AccountCredentialController.Cookie.make("synthetic-cookie", expires: expires, production: production, now: now)
            XCTAssertNil(value.domain); XCTAssertEqual(value.path, "/"); XCTAssertTrue(value.isHTTPOnly)
            XCTAssertEqual(value.isSecure, production); XCTAssertEqual(value.maxAge, 300)
            XCTAssertEqual(value.sameSite, .lax)
            XCTAssertEqual(AccountCredentialController.Cookie.proofName(production: production).hasPrefix("__Host-"), production)
            XCTAssertEqual(AccountCredentialController.Cookie.bindingName(production: production).hasPrefix("__Host-"), production)
            let cleared = AccountCredentialController.Cookie.clear(production: production)
            XCTAssertEqual(cleared.maxAge, 0); XCTAssertEqual(cleared.string, ""); XCTAssertNil(cleared.domain)
        }
    }

    func testProblemsDistinguishReauthenticationLastMethodAndOrganizationPolicy() throws {
        let invalid = AccountCredentialController.problem(.invalidProof, path: "/api/account/password")
        let last = AccountCredentialController.problem(.lastCredential, path: "/api/account/password")
        let policy = AccountCredentialController.problem(.policyDenied, path: "/api/account/password")
        XCTAssertEqual(invalid.status, .forbidden); XCTAssertEqual(last.status, .conflict); XCTAssertEqual(policy.status, .forbidden)
        XCTAssertNotEqual(invalid.problem.type, last.problem.type)
        XCTAssertNotEqual(invalid.problem.type, policy.problem.type)
        let ready = AccountCredentialController.Ready(intentID: UUID(), expiresAt: Date())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ready)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["intentID", "expiresAt"])
        let sensitive = AccountCredentialController.PasswordProof(intent: .init(id: UUID(), kind: .setPassword, target: nil, locale: "ko"),
            currentPassword: "sensitive-fixture-password", code: "123456", recoveryCode: nil)
        XCTAssertEqual(String(reflecting: sensitive), "PasswordProof([REDACTED])")
    }
}
