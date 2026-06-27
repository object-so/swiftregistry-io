import Vapor
import RegistryCore

/// (#50) 패키지 read 인가를 요청에서 해석한다. **현 단계는 익명(public-only)** — 세션 쿠키/Bearer 토큰 기반
/// 멤버십 해석은 후속 `ReadIdentityMiddleware`가 `req.readIdentity`를 채워 멤버에게 private read를 연다.
///
/// 불변식(fail-safe): 신원이 없거나 미해석이면 항상 ``ReadAuthorization/anonymous``(public만)로 좁혀진다 —
/// 인증 경로가 비어도 private이 노출되지 않는다.
extension Request {
    /// 이 요청의 패키지 read 인가 predicate. 읽기 라우트가 ``PackageQuery``에 주입한다.
    var readAuthorization: ReadAuthorization {
        // TODO(#50): ReadIdentityMiddleware 도입 시 req.readIdentity(세션/Bearer)에서 멤버십·scope를 해석해
        // private read를 멤버에게 허용. 그 전까지는 보수적으로 익명(public-only).
        .anonymous
    }
}
