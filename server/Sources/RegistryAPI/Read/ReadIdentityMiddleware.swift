import Foundation
import Vapor
import RegistryCore

/// Read credentials resolve non-rejectingly to a principal. Package access is checked in the DAL,
/// not inferred from the credential's organization or scope alone.
/// SE-0378이 정의한 두 방식을 모두 받는다:
/// - **Bearer**(`Authorization: Bearer <token>`) — `swift package-registry login --token`의 기본 흐름.
/// - **Basic**(`Authorization: Basic base64(user:pass)`) — `--username/--password` 흐름. 우리 레지스트리는
///   토큰 기반이라 **password를 토큰으로** 해석한다(#52 netrc의 `password <token>` 관례와 일치).
///
/// 세션 쿠키 경로는 두지 않는다 — 문서화된 배포 분리(`app.swiftregistry.io` 대시보드 / `registry.swiftregistry.io`
/// SwiftPM API)에서 host-only `swr_session` 쿠키는 레지스트리 호스트로 전송되지 않아 무력하기 때문이다(웹 대시보드의
/// private read는 별도 교차-호스트 메커니즘으로 후속 처리). SwiftPM 클라이언트는 어차피 `Authorization` 토큰을 쓴다.
///
/// **절대 거부하지 않는다**(read 라우트는 public-by-default). 자격증명 부재/무효/구성 누락/스토어 오류는 모두
/// 삼켜 빈 권한 집합(익명 = public-only)으로 남긴다 — 인증 경로가 비어도 private이 노출되지 않는 fail-safe이며,
/// 무효 토큰을 들고 와도 public 패키지는 정상 200을 받는다(인증 실패를 401로 바꾸지 않는다).
struct ReadIdentityMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        request.readIdentity = await resolveIdentity(request)
        return try await next.respond(to: request)
    }

    /// `Authorization`(Bearer 또는 Basic-password) 토큰을 **비-거부**로 해석해 read 신원을 만든다.
    /// **유효 토큰이면** 감사용 `actor`를 채우고(#183 Part1), `package:read`+org면 그 org를 권한 집합에 넣는다.
    /// 자격증명 부재/미구성/무효(AuthError)/오류는 익명(빈 권한 + actor nil). last-used 텔레메트리는
    /// ``PublishTokenAuthenticator``가 기록한다.
    private func resolveIdentity(_ request: Request) async -> ReadIdentity {
        guard let token = Self.bearerToken(request.headers), !token.isEmpty,
              let authenticator = request.publishAuthenticator else {
            return .anonymous
        }
        do {
            let identity: PublishIdentity
            if let cached = try request.rateLimitedIdentity(for: token) {
                identity = cached
            } else {
                identity = try await authenticator.authenticate(bearer: token, clientIP: AuthGuard.clientIP(request))
            }
            // 유효 토큰 → 인증된 요청(감사 actor). actorLabel은 비밀이 아니다(토큰 이름 등).
            let actor = ReadActor(userID: identity.userID, label: identity.actorLabel, tokenID: identity.tokenID)
            guard let orgID = identity.organizationID,
                  Permission.tokenGrants(identity.scopes, .packageRead), let principal = identity.packagePrincipal else {
                // 유효하나 이 org private 미인가(package:read 없음/org 없음) — 권한은 비지만 **인증됨**(deny 감사 대상).
                return ReadIdentity(authorizedOrgIDs: [], actor: actor)
            }
            return ReadIdentity(authorizedOrgIDs: [orgID], actor: actor, principal: principal)
        } catch {
            return .anonymous   // 비-거부: 무효/만료/폐기 토큰은 익명으로(public만, 감사 actor 없음).
        }
    }

    /// `Authorization` 헤더에서 레지스트리 토큰을 추출한다. Bearer는 토큰 그대로, Basic은 **password**를 토큰으로
    /// 본다(토큰 기반 레지스트리에서 SE-0378 Basic 모드 호환). 둘 다 없으면 nil(익명).
    static func bearerToken(_ headers: HTTPHeaders) -> String? {
        if let bearer = headers.bearerAuthorization?.token, !bearer.isEmpty { return bearer }
        if let basic = headers.basicAuthorization, !basic.password.isEmpty { return basic.password }
        return nil
    }
}
