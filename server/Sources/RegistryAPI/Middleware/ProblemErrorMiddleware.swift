import Foundation
import Vapor
import RegistryCore

/// 레지스트리 라우트 그룹의 **최외곽** 미들웨어. 던져진 모든 오류를 RFC 9457
/// `application/problem+json`으로 렌더링하고 `Content-Version: 1`을 보장한다(오류 응답에도).
/// 알 수 없는 오류는 내부 정보를 노출하지 않는 일반 500으로 매핑한다(시크릿/스택 누출 금지).
struct ProblemErrorMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        do {
            return try await next.respond(to: request)
        } catch {
            let problem = Self.problem(for: error, path: request.url.path)
            // 오류를 삼키므로 서버 로깅은 직접 수행한다(예상치 못한 5xx는 진단을 위해 report).
            if problem.status >= 500 {
                request.logger.report(error: error)
            } else {
                request.logger.debug("registry request failed: \(problem.status) \(request.url.path)")
            }
            // AbortError가 운반하는 헤더(예: 405의 Allow, WWW-Authenticate, Retry-After)는 보존한다.
            let abortHeaders = (error as? any AbortError)?.headers
            let response = Self.makeResponse(problem, preserving: abortHeaders)
            // (#50) read 캐시 정책을 **에러 응답에도** 적용한다 — 자격증명 응답의 no-store와 모든 read 응답의
            // Vary: Authorization이 404/410 등 throw 경로에서 우회되지 않도록(성공 경로는 ReadCachePolicyMiddleware).
            request.readCachePolicy?.apply(to: &response.headers)
            return response
        }
    }

    static func problem(for error: any Error, path: String) -> RegistryProblem {
        switch error {
        case let temporary as TemporaryPublishFailure:
            return temporary.problem
        case let abort as RegistryAbort:
            return abort.problem
        case let abort as any AbortError:
            return RegistryProblem(
                title: abort.status.reasonPhrase,
                status: Int(abort.status.code),
                instance: path
            )
        default:
            // 내부 오류 상세는 클라이언트에 노출하지 않는다.
            return .internalServerError(instance: path)
        }
    }

    static func makeResponse(_ problem: RegistryProblem, preserving abortHeaders: HTTPHeaders? = nil) -> Response {
        let response = Response(status: HTTPResponseStatus(statusCode: problem.status))
        // abort 헤더(Allow·WWW-Authenticate·Retry-After 등)를 보존하되, 표현 헤더는 우리가 통제한다.
        if let abortHeaders {
            let controlled: Set<String> = ["content-type", "content-length", "content-version"]
            for header in abortHeaders where !controlled.contains(header.name.lowercased()) {
                response.headers.add(name: header.name, value: header.value)
            }
        }
        response.headers.replaceOrAdd(name: .contentType, value: "application/problem+json")
        response.headers.replaceOrAdd(name: "Content-Version", value: "\(RegistryAPIVersion.supported)")
        // 협상 오류(406/415 등)도 Accept에 종속 → 공유 캐시 오염 방지.
        RegistryHeaders.ensureVaryAccept(&response.headers)
        let encoder = JSONEncoder()
        // type/instance는 URI라 슬래시를 이스케이프하지 않는다(깔끔한 `about:blank`·`/scope/name`).
        encoder.outputFormatting = .withoutEscapingSlashes
        if let data = try? encoder.encode(problem) {
            response.body = .init(data: data)
        }
        return response
    }
}
