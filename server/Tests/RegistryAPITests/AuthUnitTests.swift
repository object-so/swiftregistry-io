import RegistryCore
import XCTVapor
@testable import RegistryAPI

/// 인증 보조 순수 로직(비밀번호 정책·이메일 정규화·세션 쿠키)을 DB 없이 검증한다(CI).
final class AuthUnitTests: XCTestCase {
    // MARK: PasswordPolicy

    func testPasswordLengthBoundaries() {
        XCTAssertFalse(PasswordPolicy.isAcceptable(String(repeating: "x", count: 11)))
        XCTAssertTrue(PasswordPolicy.isAcceptable(String(repeating: "x", count: 12)))
        XCTAssertTrue(PasswordPolicy.isAcceptable(String(repeating: "x", count: 256)))
        XCTAssertFalse(PasswordPolicy.isAcceptable(String(repeating: "x", count: 257)))
    }

    func testPasswordBlocklistCaseInsensitive() {
        XCTAssertFalse(PasswordPolicy.isAcceptable("password1234"))
        XCTAssertFalse(PasswordPolicy.isAcceptable("PASSWORD1234"))
        XCTAssertFalse(PasswordPolicy.isAcceptable("Password1234"))
        XCTAssertTrue(PasswordPolicy.isAcceptable("correct horse battery staple"))
    }

    // MARK: EmailNormalization

    func testEmailNormalizeTrimsAndLowercases() {
        XCTAssertEqual(EmailNormalization.normalize("  A@B.COM  "), "a@b.com")
        XCTAssertEqual(EmailNormalization.normalize("User@Example.Com"), "user@example.com")
    }

    func testEmailValidation() {
        XCTAssertTrue(EmailNormalization.isValid("a@b.com"))
        XCTAssertTrue(EmailNormalization.isValid("user.name+tag@sub.example.com"))
        XCTAssertFalse(EmailNormalization.isValid("nodomain"))          // @ 없음
        XCTAssertFalse(EmailNormalization.isValid("a@b"))               // 도메인에 점 없음
        XCTAssertFalse(EmailNormalization.isValid("a b@c.com"))         // 공백
        XCTAssertFalse(EmailNormalization.isValid("@c.com"))            // 빈 local
        XCTAssertFalse(EmailNormalization.isValid("a@.com"))            // 도메인 선두 점
        XCTAssertFalse(EmailNormalization.isValid("a@@b.com"))          // @ 2개
    }

    // MARK: SessionCookie

    func testSessionCookieAttributes() {
        let cookie = SessionCookie.make(token: "swr_abc", expires: Date().addingTimeInterval(100), secure: true)
        XCTAssertEqual(cookie.string, "swr_abc")
        XCTAssertTrue(cookie.isHTTPOnly)
        XCTAssertTrue(cookie.isSecure)
        XCTAssertEqual(cookie.sameSite, .lax)
    }

    func testSessionCookieSecureTogglesWithEnvironment() {
        XCTAssertFalse(SessionCookie.make(token: "x", expires: Date(), secure: false).isSecure)
        XCTAssertTrue(SessionCookie.make(token: "x", expires: Date(), secure: true).isSecure)
    }

    func testSessionCookieClearedExpiresImmediately() {
        let cleared = SessionCookie.cleared(secure: false)
        XCTAssertEqual(cleared.maxAge, 0)
        XCTAssertTrue(cleared.isHTTPOnly)
    }

    // MARK: Signup gate (#544)

    func testSignupIsClosedInProductionUnlessExplicitlyEnabled() {
        XCTAssertFalse(AuthController.signupEnabled(production: true, setting: nil))
        XCTAssertFalse(AuthController.signupEnabled(production: true, setting: "false"))
        XCTAssertFalse(AuthController.signupEnabled(production: true, setting: "1"))
        XCTAssertTrue(AuthController.signupEnabled(production: true, setting: "true"))
    }

    func testSignupStaysOpenOutsideProductionUnlessDisabled() {
        XCTAssertTrue(AuthController.signupEnabled(production: false, setting: nil))
        XCTAssertFalse(AuthController.signupEnabled(production: false, setting: "false"))
    }
}
