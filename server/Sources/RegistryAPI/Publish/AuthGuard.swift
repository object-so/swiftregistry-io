import Foundation
import Vapor
import RegistryCore

/// publish 요청 인증 가드. Bearer(명시적 허용 시 Basic password) 토큰을 읽어 ``PublishAuthenticator``로 신원을
/// 해석하고, 필요한 동작(기본 `package:publish`)을 ``Permission/tokenGrants(_:_:)``로 강제한 뒤 신원을
/// `req.publishIdentity`에 둔다. scope 검사는 단순 멤버십이 아니라 **스코프 계층·레거시 매핑**을 거치므로
/// 레거시 `write` 토큰도 `package:publish`를 부여받는다(read-only 토큰은 거부). 역할(role) 기반 인가와 대상
/// 조직 바인딩은 org 컨텍스트가 있는 영속 계층(``FluentPublishStore``)이 담당한다 — 가드는 scope만 본다.
/// 실패는 ``RegistryAbort``(401/403)로 던져 ``ProblemErrorMiddleware``가 problem+json으로 렌더한다.
struct AuthGuard: AsyncMiddleware {
    /// 요구 동작. **정규 동작**(`package:*`/`org:*`)으로 지정한다 — 레거시 값(read/write/admin)은
    /// ``Permission/tokenGrants(_:_:)``가 부여 집합에 넣지 않아 항상 거부되므로 `required`로 쓰지 않는다.
    let requiredScope: TokenScope

    let allowBasic: Bool
    let allowTrustedPublishing: Bool

    init(require requiredScope: TokenScope = .packagePublish, allowBasic: Bool = false, allowTrustedPublishing: Bool = false) {
        self.allowBasic = allowBasic
        self.requiredScope = requiredScope
        self.allowTrustedPublishing = allowTrustedPublishing
    }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard let authenticator = request.publishAuthenticator else {
            // 인증기 미구성(구성 오류) — 인증을 우회하지 않도록 fail-closed 500.
            request.logger.error("publish 인증기가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: request.url.path))
        }
        let token = allowBasic ? ReadIdentityMiddleware.bearerToken(request.headers) : request.headers.bearerAuthorization?.token
        guard let bearer = token, !bearer.isEmpty else {
            throw unauthorized(request.url.path)
        }
        let identity: PublishIdentity
        do {
            if let cached = try request.rateLimitedIdentity(for: bearer) {
                identity = cached
            } else {
                identity = try await authenticator.authenticate(bearer: bearer, clientIP: Self.clientIP(request))
            }
        } catch is AuthError {
            // 토큰 부재/무효/만료를 구분하지 않고 일반 401(자격증명 enumeration 방지).
            throw unauthorized(request.url.path)
        }
        // 신원은 **인증 성공 즉시**(scope 검사 전) 저장한다 — scope 부족 403도 실패 감사가 actor/org에 귀속할 수
        // 있도록(미저장 시 PublishAuditMiddleware가 anonymous로 기록). 핸들러는 가드 통과(아래 return) 후에만
        // 실행되므로, 403 경로에서 신원을 저장해도 인가 우회는 발생하지 않는다.
        request.storage[PublishIdentityKey.self] = identity
        let permitted = identity.trustedPublishingCredentialID == nil
            ? Permission.tokenGrants(identity.scopes, requiredScope)
            : allowTrustedPublishing && requiredScope == .packagePublish
        guard permitted else {
            throw RegistryAbort(.forbidden(
                detail: "이 작업에는 '\(requiredScope.rawValue)' 권한이 필요합니다.",
                instance: request.url.path
            ))
        }
        return try await next.respond(to: request)
    }

    /// `X-Forwarded-For`를 신뢰할지 여부. **클라이언트가 위조 가능**하므로 기본은 **불신**(secure-by-default)이며,
    /// 신뢰 프록시(edge) 뒤에 배포한 운영자가 `TRUST_X_FORWARDED_FOR`로 명시 opt-in할 때만 신뢰한다.
    static var trustForwardedFor: Bool {
        switch Environment.get("TRUST_X_FORWARDED_FOR")?.lowercased() {
        case "1", "true", "yes": return true
        default: return false
        }
    }

    /// 클라이언트 IP(감사·last-used용). XFF는 위조 가능해 기본은 **소켓 peer 주소**만 쓰고, `TRUST_X_FORWARDED_FOR`
    /// opt-in 시에만 첫 홉을 신뢰한다. 어느 경우에도 **인가에는 쓰지 않는** best-effort 텔레메트리다. 첫 홉이 IPv6
    /// 최대 표기(스코프 포함, 45자)를 넘으면 무시한다 — 임의 길이 공격자 문자열이 `last_used_ip`에 저장되는 것 방지.
    static func clientIP(_ request: Request) -> String? {
        clientIP(forwardedFor: request.headers.first(name: "X-Forwarded-For"),
                 // Vapor의 peerAddress는 전달 헤더를 자동 신뢰하므로 소켓 원격 주소를 쓴다.
                 peer: request.remoteAddress?.ipAddress,
                 trustForwarded: trustForwardedFor)
    }

    /// ``clientIP(_:)``의 **순수** 코어(DB·Request 없이 단위 테스트 가능). 신뢰 시 XFF 첫 홉(45자 이내)을, 아니면
    /// peer 주소를 반환한다.
    static func clientIP(forwardedFor: String?, peer: String?, trustForwarded: Bool) -> String? {
        if trustForwarded,
           let forwarded = forwardedFor?.split(separator: ",").first?.trimmingCharacters(in: .whitespaces),
           !forwarded.isEmpty, forwarded.count <= 45 {
            return forwarded
        }
        return peer
    }

    private func unauthorized(_ path: String) -> RegistryAbort {
        RegistryAbort(.unauthorized(detail: "유효한 레지스트리 토큰이 필요합니다.", instance: path),
                      headers: ["WWW-Authenticate": allowBasic ? "Bearer, Basic realm=\"swift-registry\"" : "Bearer"])
    }
}

struct PublishIdentityKey: StorageKey {
    typealias Value = PublishIdentity
}

extension Request {
    /// ``AuthGuard``가 인증한 발행 주체(가드 통과 후에만 존재).
    var publishIdentity: PublishIdentity? { storage[PublishIdentityKey.self] }
}
