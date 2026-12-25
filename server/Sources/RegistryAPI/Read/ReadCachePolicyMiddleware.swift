import Foundation
import Vapor

/// (#50) read 응답의 캐시 정책. read 인가는 `Authorization` 헤더에 종속되므로 **모든 read 응답**(성공/에러,
/// 익명/인증 무관)에 `Vary: Authorization`을 달아 공유/CDN 캐시가 자격증명별로 키링하게 한다 — 익명에게 숨긴
/// private 404가 캐시돼 유효 토큰 요청에 재생되는 cross-identity 누출을 막는다. 추가로 **자격증명을 제시한**
/// 응답은 private 패키지를 담을 수 있어 `Cache-Control: private, no-store`로 덮어써 공유 캐시에 남지 않게 한다.
///
/// 정책을 ``Request/readCachePolicy``에 적재해 **성공 경로**(이 미들웨어)와 **에러 경로**
/// (``ProblemErrorMiddleware``가 던져진 오류를 렌더할 때)에서 같은 정책을 적용한다 — 에러 응답(404/410 등)이
/// 정책을 우회하지 않도록.
struct ReadCachePolicy: Sendable {
    /// 변경 가능한 공개 읽기 응답의 공통 캐시 정책.
    static let publicMutable = "public, max-age=60"

    /// A cached package response must be checked again before reuse after a visibility change.
    static let publicPackage = "public, no-cache, must-revalidate"

    /// 요청이 read 자격증명(`Authorization`)을 제시했는가. true면 응답을 공유 캐시 금지로 만든다.
    let credentialed: Bool

    /// 응답 헤더에 정책을 적용한다(성공/에러 공통). Vary는 항상, no-store는 자격증명 제시 시, 익명 응답에 지시가 없으면 재검증을 요구한다.
    func apply(to headers: inout HTTPHeaders) {
        headers.add(name: .vary, value: "Authorization")
        if credentialed {
            headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        } else if !headers.contains(name: .cacheControl) {
            // 지시가 없는 404는 캐시가 임의 기간 재사용할 수 있어, 격리를 풀거나 새로 발행한 뒤에도 남을 수 있다.
            headers.add(name: .cacheControl, value: Self.publicPackage)
        }
    }
}

struct ReadCachePolicyKey: StorageKey {
    typealias Value = ReadCachePolicy
}

extension Request {
    /// ``ReadCachePolicyMiddleware``가 적재한 read 캐시 정책(에러 렌더러가 읽어 적용; 미설정이면 nil).
    var readCachePolicy: ReadCachePolicy? {
        get { storage[ReadCachePolicyKey.self] }
        set { storage[ReadCachePolicyKey.self] = newValue }
    }
}

struct ReadCachePolicyMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        // 정책을 **next 호출 전에** 적재한다 — 핸들러가 throw하면 응답을 못 받지만, 바깥의 ProblemErrorMiddleware가
        // 이 정책을 읽어 에러 응답에 적용한다(에러 경로 우회 방지).
        let policy = ReadCachePolicy(credentialed: Self.presentedCredentials(request))
        request.readCachePolicy = policy
        let response = try await next.respond(to: request)
        policy.apply(to: &response.headers)
        return response
    }

    /// 요청이 read 자격증명(`Authorization`: Bearer 또는 Basic)을 제시했는가. 세션 쿠키는 보지 않는다
    /// (배포 분리에서 레지스트리 호스트에 도달하지 않음 — ``ReadIdentityMiddleware`` 참고).
    static func presentedCredentials(_ request: Request) -> Bool {
        ReadIdentityMiddleware.bearerToken(request.headers) != nil
    }
}
