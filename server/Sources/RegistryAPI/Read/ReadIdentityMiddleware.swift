import Foundation
import Vapor
import RegistryCore

/// (#50) read 요청의 인가 신원을 **비-거부**로 해석해 ``Request/readIdentity``를 채운다. 두 경로를 본다:
/// (1) `swr_session` 쿠키(웹 UI) → ``SessionManaging/resolveActor``로 actor를 얻어 `package:read`를 부여하는
///     역할(owner/admin/member 전부)의 멤버십 org를, (2) `Authorization: Bearer`(SwiftPM/CLI가 netrc로 보냄)
///     → ``PublishAuthenticator``로 토큰을 해석해 `package:read` scope를 부여하면 그 토큰의 org를 권한 집합에 넣는다.
///
/// **절대 거부하지 않는다**(read 라우트는 public-by-default). 자격증명 부재/무효/구성 누락/스토어 오류는 모두
/// 삼켜 빈 권한 집합(익명 = public-only)으로 남긴다 — 인증 경로가 비어도 private이 노출되지 않는 fail-safe이며,
/// 무효 토큰을 들고 와도 public 패키지는 정상 200을 받는다(인증 실패를 401로 바꾸지 않는다).
struct ReadIdentityMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        var authorized: Set<UUID> = []
        authorized.formUnion(await sessionOrgs(request))
        authorized.formUnion(await bearerOrgs(request))
        request.readIdentity = ReadIdentity(authorizedOrgIDs: authorized)
        return try await next.respond(to: request)
    }

    /// 세션 쿠키 → actor → `package:read`를 부여하는 역할의 멤버십 org id 집합. 미구성/무효/오류는 빈 집합.
    private func sessionOrgs(_ request: Request) async -> Set<UUID> {
        guard let token = request.cookies[SessionCookie.name]?.string, !token.isEmpty,
              let store = request.sessionStore, let hasher = request.application.tokenHasher else {
            return []
        }
        do {
            guard let actor = try await store.resolveActor(tokenHash: hasher.hash(token), now: Date()) else {
                return []
            }
            return Set(actor.memberships
                .filter { Permission.roleGrants($0.role, .packageRead) }
                .map(\.organizationID))
        } catch {
            return []   // 비-거부: 세션 해석 실패는 익명으로.
        }
    }

    /// Bearer 토큰 → `package:read` scope를 부여하면 그 토큰의 org id. 미구성/무효(AuthError)/오류는 빈 집합.
    /// last-used 텔레메트리는 ``PublishTokenAuthenticator``가 기록한다(read 인증도 사용 기록 대상).
    private func bearerOrgs(_ request: Request) async -> Set<UUID> {
        guard let bearer = request.headers.bearerAuthorization?.token, !bearer.isEmpty,
              let authenticator = request.publishAuthenticator else {
            return []
        }
        do {
            let identity = try await authenticator.authenticate(bearer: bearer, clientIP: AuthGuard.clientIP(request))
            guard let orgID = identity.organizationID,
                  Permission.tokenGrants(identity.scopes, .packageRead) else {
                return []
            }
            return [orgID]
        } catch {
            return []   // 비-거부: 무효/만료/폐기 토큰은 익명으로(public만).
        }
    }
}
