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
            return Self.makeResponse(problem)
        }
    }

    static func problem(for error: any Error, path: String) -> RegistryProblem {
        switch error {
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

    static func makeResponse(_ problem: RegistryProblem) -> Response {
        let response = Response(status: HTTPResponseStatus(statusCode: problem.status))
        response.headers.replaceOrAdd(name: .contentType, value: "application/problem+json")
        response.headers.replaceOrAdd(name: "Content-Version", value: "\(RegistryMediaType.supportedVersion)")
        let encoder = JSONEncoder()
        // type/instance는 URI라 슬래시를 이스케이프하지 않는다(깔끔한 `about:blank`·`/scope/name`).
        encoder.outputFormatting = .withoutEscapingSlashes
        if let data = try? encoder.encode(problem) {
            response.body = .init(data: data)
        }
        return response
    }
}
