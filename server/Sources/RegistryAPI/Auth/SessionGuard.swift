import Foundation
import Vapor
import RegistryCore

/// 세션 쿠키 인증 가드. `swr_session` 쿠키의 평문 토큰을 해시해 세션을 해석하고 ``AuthenticatedActor``를
/// `req.authenticatedActor`에 둔다. 미인증(쿠키 없음/만료/폐기/미일치)은 401, 스토어/해셔 미구성은
/// fail-closed 500. 향후 세션 보호 라우트(#47/#50 등)가 재사용한다.
struct SessionGuard: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard let store = request.sessionStore, let hasher = request.application.tokenHasher else {
            request.logger.error("세션 스토어/해셔가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: request.url.path))
        }
        guard let token = request.cookies[SessionCookie.name]?.string, !token.isEmpty else {
            throw Self.unauthorized(request.url.path)
        }
        try DashboardCSRF.validate(request, hasher: hasher)
        let hash = hasher.hash(token)
        guard let actor = try await store.resolveActor(tokenHash: hash, now: Date()) else {
            // 만료/폐기/미일치를 구분하지 않고 일반 401(세션 enumeration 방지).
            throw Self.unauthorized(request.url.path)
        }
        request.authenticatedActor = actor
        return try await next.respond(to: request)
    }

    static func unauthorized(_ path: String) -> RegistryAbort {
        RegistryAbort(.unauthorized(detail: "로그인이 필요합니다.", instance: path))
    }
}
