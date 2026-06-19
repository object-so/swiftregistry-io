import Vapor
import RegistryCore

/// SE-0292 콘텐츠 협상 미들웨어(레지스트리 라우트 그룹에 적용). **API 버전만** 검증한다:
/// - 미지원 API 버전(예: v2) → `415`(``ProblemErrorMiddleware``가 problem+json으로 렌더).
/// - Accept 부재/`*/*` → 기본 v1로 서빙(SE-0292 권장).
/// 협상된 미디어 타입은 `req.registryMediaType`로 핸들러에 전달(핸들러가 엔드포인트별 suffix를 강제).
/// 성공 응답에 `Content-Version: 1`을 스탬프한다(오류 경로는 ProblemErrorMiddleware가 별도로 보장).
struct ContentNegotiationMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        switch RegistryNegotiation.negotiate(accept: request.headers[.accept]) {
        case .unsupportedVersion(let version):
            throw RegistryAbort(.unsupportedMediaType(
                detail: "지원하지 않는 레지스트리 API 버전 v\(version)입니다(지원: v\(RegistryAPIVersion.supported)).",
                instance: request.url.path
            ))
        case .malformed:
            throw RegistryAbort(.badRequest(
                detail: "Accept 헤더의 레지스트리 API 버전 형식이 잘못되었습니다.",
                instance: request.url.path
            ))
        case .notAcceptable:
            // 경로 확장자(.json/.swift/.zip)가 표현을 선택했으면 Accept 기반 406으로 막지 않는다 — SE-0292는
            // 경로 확장자를 표현 선택자로 쓰므로 경로가 Accept를 이긴다(미버전 검증은 위에서 이미 적용됨).
            // 확장자가 없는 경로(예: 메타데이터)만 q=0/비호환 Accept로 406.
            if Self.pathSelectsRepresentation(request) {
                request.storage[RegistryAcceptKey.self] = .any
            } else {
                throw RegistryAbort(.notAcceptable(
                    detail: "요청한 레지스트리 표현을 제공할 수 없습니다(q=0).",
                    instance: request.url.path
                ))
            }
        case .acceptable(let accept):
            request.storage[RegistryAcceptKey.self] = accept
        case .absent:
            request.storage[RegistryAcceptKey.self] = .any
        }

        let response = try await next.respond(to: request)
        response.headers.replaceOrAdd(name: "Content-Version", value: "\(RegistryAPIVersion.supported)")
        // 응답은 Accept(표현·API 버전)에 따라 달라지므로 공유 캐시가 오염되지 않도록 Vary를 보장한다.
        RegistryHeaders.ensureVaryAccept(&response.headers)
        return response
    }

    /// 요청 경로의 마지막 세그먼트가 표현 확장자(.json/.swift/.zip)로 끝나는지 — 그렇다면 표현이 경로로
    /// 이미 선택된 것이라 Accept 기반 406을 적용하지 않는다.
    private static func pathSelectsRepresentation(_ request: Request) -> Bool {
        guard let last = request.url.path.split(separator: "/").last else { return false }
        return last.hasSuffix(".json") || last.hasSuffix(".swift") || last.hasSuffix(".zip")
    }
}

/// 레지스트리 응답 헤더 보조 유틸.
enum RegistryHeaders {
    /// `Vary`에 `Accept`가 없으면 추가한다(기존 Vary 토큰은 보존).
    static func ensureVaryAccept(_ headers: inout HTTPHeaders) {
        let existing = headers[.vary]
        let alreadyVaries = existing.contains { value in
            value.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Accept") == .orderedSame }
        }
        if !alreadyVaries { headers.add(name: .vary, value: "Accept") }
    }
}
