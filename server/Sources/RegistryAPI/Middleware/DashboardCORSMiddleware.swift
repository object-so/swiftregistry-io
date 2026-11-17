import Foundation
import Vapor

struct DashboardCORSMiddleware: Middleware {
    private let cors: CORSMiddleware

    init(origins: [String]) {
        cors = CORSMiddleware(configuration: .init(
            allowedOrigin: .any(origins),
            allowedMethods: [.GET, .POST, .PUT, .PATCH, .DELETE, .OPTIONS],
            allowedHeaders: [.accept, .authorization, .contentType, DashboardCSRF.header, HTTPHeaders.Name(AccountContextGuard.headerName)],
            allowCredentials: true))
    }

    static func origins(_ raw: String?, production: Bool) throws -> [String] {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty { return [production ? "https://app.swiftregistry.io" : "http://localhost:3000"] }
        return try Array(Set(value.split(separator: ",", omittingEmptySubsequences: false).map { item in
            let origin = try RegistryBaseURL.validated(item.trimmingCharacters(in: .whitespacesAndNewlines), requireHTTPS: production)
            var parts = URLComponents(string: origin)!
            parts.host = parts.host?.lowercased()
            if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) { parts.port = nil }
            return parts.string!
        })).sorted()
    }

    func respond(to request: Request, chainingTo next: any Responder) -> EventLoopFuture<Response> {
        guard (request.url.path == "/api" || request.url.path.hasPrefix("/api/")),
              !OperatorRealmMiddleware.isOperatorPath(request.url.path),
              !PublicReadCORSMiddleware.isIncidentPath(request.url.path) else { return next.respond(to: request) }
        return cors.respond(to: request, chainingTo: next).map { response in
            // Vapor's .any allow-list does not add Vary, unlike .originBased.
            response.headers.add(name: .vary, value: "Origin")
            return response
        }
    }
}
