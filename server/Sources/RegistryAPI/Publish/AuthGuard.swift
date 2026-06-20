import Vapor
import RegistryCore

/// publish 요청 인증 가드. `Authorization: Bearer <token>`를 읽어 ``PublishAuthenticator``로 신원을
/// 해석하고, 필요한 scope(기본 `.write`)를 강제한 뒤 신원을 `req.publishIdentity`에 둔다. 실패는
/// ``RegistryAbort``(401/403)로 던져 ``ProblemErrorMiddleware``가 problem+json으로 렌더한다.
struct AuthGuard: AsyncMiddleware {
    let requiredScope: TokenScope

    init(require requiredScope: TokenScope = .write) {
        self.requiredScope = requiredScope
    }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard let authenticator = request.publishAuthenticator else {
            // 인증기 미구성(구성 오류) — 인증을 우회하지 않도록 fail-closed 500.
            request.logger.error("publish 인증기가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: request.url.path))
        }
        guard let bearer = request.headers.bearerAuthorization?.token, !bearer.isEmpty else {
            throw Self.unauthorized(request.url.path)
        }
        let identity: PublishIdentity
        do {
            identity = try await authenticator.authenticate(bearer: bearer)
        } catch is AuthError {
            // 토큰 부재/무효/만료를 구분하지 않고 일반 401(자격증명 enumeration 방지).
            throw Self.unauthorized(request.url.path)
        }
        guard identity.hasScope(requiredScope) else {
            throw RegistryAbort(.forbidden(
                detail: "이 작업에는 '\(requiredScope.rawValue)' 권한이 필요합니다.",
                instance: request.url.path
            ))
        }
        request.storage[PublishIdentityKey.self] = identity
        return try await next.respond(to: request)
    }

    private static func unauthorized(_ path: String) -> RegistryAbort {
        RegistryAbort(.unauthorized(detail: "유효한 Bearer 토큰이 필요합니다.", instance: path),
                      headers: ["WWW-Authenticate": "Bearer"])
    }
}

struct PublishIdentityKey: StorageKey {
    typealias Value = PublishIdentity
}

extension Request {
    /// ``AuthGuard``가 인증한 발행 주체(가드 통과 후에만 존재).
    var publishIdentity: PublishIdentity? { storage[PublishIdentityKey.self] }
}
