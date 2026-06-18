import Vapor
import RegistryCore

/// SE-0292 콘텐츠 협상 미들웨어(레지스트리 라우트 그룹에 적용). **API 버전만** 검증한다:
/// - 미지원 API 버전(예: v2) → `415`(``ProblemErrorMiddleware``가 problem+json으로 렌더).
/// - Accept 부재/`*/*` → 기본 v1로 서빙(SE-0292 권장).
/// 협상된 미디어 타입은 `req.registryMediaType`로 핸들러에 전달(핸들러가 엔드포인트별 suffix를 강제).
/// 성공 응답에 `Content-Version: 1`을 스탬프한다(오류 경로는 ProblemErrorMiddleware가 별도로 보장).
struct ContentNegotiationMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        switch RegistryMediaType.negotiate(accept: request.headers[.accept]) {
        case .unsupportedVersion(let version):
            throw RegistryAbort(.unsupportedMediaType(
                detail: "지원하지 않는 레지스트리 API 버전 v\(version)입니다(지원: v\(RegistryMediaType.supportedVersion)).",
                instance: request.url.path
            ))
        case .malformed:
            throw RegistryAbort(.badRequest(
                detail: "Accept 헤더의 레지스트리 API 버전 형식이 잘못되었습니다.",
                instance: request.url.path
            ))
        case .notAcceptable:
            throw RegistryAbort(.notAcceptable(
                detail: "요청한 레지스트리 표현을 제공할 수 없습니다(q=0).",
                instance: request.url.path
            ))
        case .acceptable(let mediaType):
            request.storage[RegistryMediaTypeKey.self] = mediaType
        case .absent:
            request.storage[RegistryMediaTypeKey.self] = RegistryMediaType(apiVersion: 1, suffix: .unspecified)
        }

        let response = try await next.respond(to: request)
        response.headers.replaceOrAdd(name: "Content-Version", value: "\(RegistryMediaType.supportedVersion)")
        return response
    }
}
