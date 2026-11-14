import Vapor

/// Account/security responses, including errors and credential options, must never enter shared caches.
struct AccountSecurityBoundary: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response: Response
        do { response = try await next.respond(to: request) }
        catch {
            let problem = ProblemErrorMiddleware.problem(for: error, path: request.url.path)
            if problem.status >= 500 { request.logger.error("Account security request failed") }
            response = ProblemErrorMiddleware.makeResponse(problem, preserving: (error as? any AbortError)?.headers)
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        response.headers.replaceOrAdd(name: .vary, value: "Cookie")
        return response
    }
}
