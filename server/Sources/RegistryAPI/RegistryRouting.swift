import Vapor

/// 레지스트리 읽기 라우트의 공통 그룹. 미들웨어 순서를 한곳에서 정의한다:
/// **최외곽** ``ProblemErrorMiddleware``(모든 오류 → `application/problem+json` + `Content-Version`)
/// → ``ContentNegotiationMiddleware``(API 버전 협상, 성공에 `Content-Version` 스탬프).
/// 이후 페이즈의 라우트 컬렉션은 이 그룹에 등록한다(`healthz`/`readyz`는 그룹 밖).
enum RegistryRouting {
    static func group(_ routes: any RoutesBuilder) -> any RoutesBuilder {
        routes.grouped(ProblemErrorMiddleware(), ContentNegotiationMiddleware())
    }
}
