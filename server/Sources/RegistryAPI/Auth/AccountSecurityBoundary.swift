import Foundation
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

/// Bind self-service actions to the account displayed before a shared browser session can change.
struct AccountContextGuard: AsyncMiddleware {
    static let headerName = "X-Account-User-ID"

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let values = request.headers[Self.headerName]
        if values.isEmpty, [.GET, .HEAD, .OPTIONS].contains(request.method) {
            return try await next.respond(to: request)
        }
        guard values.count == 1, values[0].utf8.count == 36,
              let expected = UUID(uuidString: values[0]),
              let actor = request.authenticatedActor, expected == actor.userID else {
            throw SessionGuard.unauthorized(request.url.path)
        }
        return try await next.respond(to: request)
    }
}
