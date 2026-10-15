import Vapor
import RegistryCore

/// SE-0378 발행: `POST /login`. stock `swift package-registry login`이 자격증명을 검증하는 엔드포인트.
/// 제시된 Bearer 또는 Basic(password=토큰, username 무시) 자격증명을 기존 발행 인증 경로
/// (``PublishAuthenticator``)로 검증만 하고, 리소스 접근·영속은 하지 않는다. 협상 그룹(Content-Version 등
/// SE-0292 read/publish 전용 규약) 밖의 앱 루트 라우트다 — SE-0378 자체가 그런 헤더를 요구하지 않는다.
struct LoginController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.post("login", use: login)
    }

    /// SE-0378: 성공 200, 그 외 401(자격증명 enumeration 방지 위해 사유 구분 없음). 요청/응답 바디는
    /// 스펙이 규정하지 않으므로 빈 본문.
    func login(_ req: Request) async throws -> Response {
        let path = req.url.path
        guard let authenticator = req.publishAuthenticator else {
            req.logger.error("publish 인증기가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        guard let token = Self.extractToken(req.headers), !token.isEmpty else {
            throw Self.unauthorized(path)
        }
        do {
            if try req.rateLimitedIdentity(for: token) == nil {
                _ = try await authenticator.authenticate(bearer: token, clientIP: AuthGuard.clientIP(req))
            }
        } catch is AuthError {
            throw Self.unauthorized(path)
        }
        return Response(status: .ok)
    }

    /// SE-0378: `Authorization: Bearer <token>` 또는 `Basic base64(user:<token>)`(토큰 기반이라 password를
    /// 토큰으로 해석, username 무시) — read 경로(``ReadIdentityMiddleware``)와 동일 패턴.
    static func extractToken(_ headers: HTTPHeaders) -> String? {
        if let bearer = headers.bearerAuthorization?.token, !bearer.isEmpty { return bearer }
        if let basic = headers.basicAuthorization, !basic.password.isEmpty { return basic.password }
        return nil
    }

    private static func unauthorized(_ path: String) -> RegistryAbort {
        RegistryAbort(.unauthorized(detail: "유효한 자격증명이 필요합니다.", instance: path),
                      headers: ["WWW-Authenticate": "Bearer"])
    }
}
