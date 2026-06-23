import Foundation
import Vapor

/// 세션 쿠키 구성. `HttpOnly`(JS 접근 차단) + `SameSite=Lax`(CSRF 완화) + `Path=/`이며, `Secure`는 **운영에서만**
/// 켠다(dev/test는 http). 쿠키 값은 평문 세션 토큰(서버는 해시로 조회).
enum SessionCookie {
    static let name = "swr_session"
    /// 세션 수명(절대 만료). 쿠키 Max-Age와 DB `expires_at`을 동일하게 맞춘다.
    static let ttl: TimeInterval = 60 * 60 * 24 * 7   // 7일

    /// 로그인 성공 시 설정할 쿠키. `secure`는 호출부가 `app.environment == .production`으로 전달한다.
    static func make(token: String, expires: Date, secure: Bool) -> HTTPCookies.Value {
        HTTPCookies.Value(
            string: token,
            expires: expires,
            maxAge: Int(ttl),
            domain: nil,
            path: "/",
            isSecure: secure,
            isHTTPOnly: true,
            sameSite: .lax
        )
    }

    /// 로그아웃 시 즉시 만료시키는 쿠키(Max-Age 0, 빈 값).
    static func cleared(secure: Bool) -> HTTPCookies.Value {
        HTTPCookies.Value(
            string: "",
            maxAge: 0,
            domain: nil,
            path: "/",
            isSecure: secure,
            isHTTPOnly: true,
            sameSite: .lax
        )
    }
}
