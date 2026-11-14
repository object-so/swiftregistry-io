import Foundation
import Vapor

/// Management responses must not survive a session or membership change in an HTTP cache.
struct DashboardCachePolicyMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let path = request.url.path.removingPercentEncoding ?? request.url.path
        guard path.split(separator: "/").first?.lowercased() == "api",
              !PublicReadCORSMiddleware.isIncidentPath(request.url.path) else {
            return try await next.respond(to: request)
        }
        // This outer boundary also covers errors and short-circuit responses from CORS/rate limits.
        let response = try await ProblemErrorMiddleware().respond(to: request, chainingTo: next)
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        response.headers.add(name: .vary, value: "Cookie")
        response.headers.add(name: .vary, value: "Authorization")
        return response
    }
}
