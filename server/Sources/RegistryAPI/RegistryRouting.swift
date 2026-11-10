import Vapor

/// 레지스트리 읽기 라우트의 공통 그룹. ``ContentNegotiationMiddleware``(API 버전 협상,
/// 성공에 `Content-Version` 스탬프)를 적용한다. 이후 페이즈의 라우트 컬렉션은 이 그룹에 등록한다.
///
/// 오류 렌더링(``ProblemErrorMiddleware``)은 **앱 전역**(`installProblemRenderer`)에 둔다 —
/// 그룹 미들웨어는 매칭된 라우트에만 적용되므로, 라우터 미스(404/405)까지 `application/problem+json`
/// 으로 렌더링하려면 전역이어야 한다.
enum RegistryRouting {
    /// 모든 오류(라우터 미스 포함)를 problem+json으로 렌더링하도록 설치한다.
    /// 오류는 throw 지점에 가장 가까운(가장 안쪽) 미들웨어가 먼저 잡으므로, Vapor 기본 ErrorMiddleware
    /// 보다 안쪽이 되도록 **append**한다 — 그래야 기본 렌더러 대신 problem+json이 적용된다.
    static func installProblemRenderer(_ app: Application) {
        app.middleware.use(ProblemErrorMiddleware())
        app.middleware.use(DashboardCachePolicyMiddleware(), at: .beginning)
    }

    /// 협상 미들웨어를 적용한 레지스트리 라우트 그룹.
    static func group(_ routes: any RoutesBuilder) -> any RoutesBuilder {
        routes.grouped(ContentNegotiationMiddleware())
    }
}
