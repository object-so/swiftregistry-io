import Foundation
import Vapor
import RegistryCore

/// publish 요청 인증 가드. `Authorization: Bearer <token>`를 읽어 ``PublishAuthenticator``로 신원을
/// 해석하고, 필요한 동작(기본 `package:publish`)을 ``Permission/tokenGrants(_:_:)``로 강제한 뒤 신원을
/// `req.publishIdentity`에 둔다. scope 검사는 단순 멤버십이 아니라 **스코프 계층·레거시 매핑**을 거치므로
/// 레거시 `write` 토큰도 `package:publish`를 부여받는다(read-only 토큰은 거부). 역할(role) 기반 인가와 대상
/// 조직 바인딩은 org 컨텍스트가 있는 영속 계층(``FluentPublishStore``)이 담당한다 — 가드는 scope만 본다.
/// 실패는 ``RegistryAbort``(401/403)로 던져 ``ProblemErrorMiddleware``가 problem+json으로 렌더한다.
struct AuthGuard: AsyncMiddleware {
    /// 요구 동작. **정규 동작**(`package:*`/`org:*`)으로 지정한다 — 레거시 값(read/write/admin)은
    /// ``Permission/tokenGrants(_:_:)``가 부여 집합에 넣지 않아 항상 거부되므로 `required`로 쓰지 않는다.
    let requiredScope: TokenScope

    init(require requiredScope: TokenScope = .packagePublish) {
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
            identity = try await authenticator.authenticate(bearer: bearer, clientIP: Self.clientIP(request))
        } catch is AuthError {
            // 토큰 부재/무효/만료를 구분하지 않고 일반 401(자격증명 enumeration 방지).
            throw Self.unauthorized(request.url.path)
        }
        guard Permission.tokenGrants(identity.scopes, requiredScope) else {
            throw RegistryAbort(.forbidden(
                detail: "이 작업에는 '\(requiredScope.rawValue)' 권한이 필요합니다.",
                instance: request.url.path
            ))
        }
        request.storage[PublishIdentityKey.self] = identity
        return try await next.respond(to: request)
    }

    /// 클라이언트 IP(감사·last-used용). 프록시 뒤를 고려해 `X-Forwarded-For`의 첫 홉을 우선하고, 없으면
    /// 소켓 peer 주소를 쓴다. `X-Forwarded-For`는 **클라이언트가 위조 가능**하므로(신뢰 프록시 계층 없이)
    /// 인가에는 절대 쓰지 않고 best-effort 텔레메트리로만 쓴다. 첫 홉은 IPv6 최대 표기(스코프 포함)를 넘는
    /// 길이(45자)면 무시한다 — 임의 길이의 공격자 문자열이 `last_used_ip`(텍스트 컬럼)에 저장되는 것을 막는다.
    static func clientIP(_ request: Request) -> String? {
        if let forwarded = request.headers.first(name: "X-Forwarded-For")?
            .split(separator: ",").first?.trimmingCharacters(in: .whitespaces),
           !forwarded.isEmpty, forwarded.count <= 45 {
            return forwarded
        }
        return request.peerAddress?.ipAddress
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
