import Vapor
import RegistryCore

/// ``RegistryProblem``을 실어 던지는 Vapor 오류. 핸들러는 이 하나의 타입을 던지고,
/// ``ProblemErrorMiddleware``가 `application/problem+json`으로 렌더링한다.
struct RegistryAbort: AbortError {
    let problem: RegistryProblem
    /// 응답에 보존할 추가 헤더(예: 401의 `WWW-Authenticate: Bearer`). ``ProblemErrorMiddleware``가 보존한다.
    let headers: HTTPHeaders

    init(_ problem: RegistryProblem, headers: HTTPHeaders = [:]) {
        self.problem = problem
        self.headers = headers
    }

    /// 도메인 오류로부터 생성하고, `instance`(요청 경로)를 채운다.
    init(_ readError: RegistryReadError, instance: String? = nil) {
        var problem = readError.problem
        if problem.instance == nil { problem.instance = instance }
        self.problem = problem
        self.headers = [:]
    }

    var status: HTTPResponseStatus { HTTPResponseStatus(statusCode: problem.status) }
    var reason: String { problem.title }
}
