import Foundation
import Vapor

/// (#50) read 응답의 캐시 정책을 **자격증명 제시 여부**로 강제한다. `Authorization` 헤더 또는 `swr_session` 쿠키를
/// 제시한 요청의 응답은 private 패키지를 담을 수 있으므로 **공유 캐시 금지**(`Cache-Control: private, no-store`
/// + `Vary: Authorization`)로 덮어쓴다 — 컨트롤러가 단 `public, max-age=60`이 공유/CDN 캐시에 private 응답을
/// 남겨 다른 사용자에게 재생되는 누출을 막는다. 익명 요청(자격증명 없음)은 enforcement상 public 패키지만 받으므로
/// 컨트롤러의 `public` 캐시 헤더를 그대로 둔다.
///
/// 정확히 visibility별로 가르려면 DTO에 visibility를 실어야 하지만, "자격증명 제시 → no-store"는 그보다 단순하고
/// **보수적으로 안전**하다(인증된 public read의 캐시 가능성을 약간 희생할 뿐, private 누출은 구조적으로 차단).
struct ReadCachePolicyMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response = try await next.respond(to: request)
        if Self.presentedCredentials(request) {
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            response.headers.add(name: .vary, value: "Authorization")
        }
        return response
    }

    /// 요청이 read 자격증명(Bearer 토큰 또는 `swr_session` 세션 쿠키)을 제시했는가.
    static func presentedCredentials(_ request: Request) -> Bool {
        if let bearer = request.headers.bearerAuthorization?.token, !bearer.isEmpty { return true }
        if let cookie = request.cookies[SessionCookie.name]?.string, !cookie.isEmpty { return true }
        return false
    }
}
