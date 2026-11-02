import Foundation
import RegistryCore
import Vapor

/// Anonymous browser reads have a separate origin policy from credentialed dashboard writes.
struct PublicReadCORSMiddleware: Middleware {
    private let cors: CORSMiddleware

    init(origins: [String]) {
        cors = CORSMiddleware(configuration: .init(
            allowedOrigin: .any(origins),
            allowedMethods: [.GET, .OPTIONS],
            allowedHeaders: [.accept, .acceptLanguage],
            allowCredentials: false,
            cacheExpiration: nil,
            exposedHeaders: ["Content-Version", .retryAfter]))
    }

    static func origins(_ raw: String?, production: Bool) throws -> [String] {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty {
            return production ? ["https://app.swiftregistry.io", "https://swiftregistry.io"] : ["http://localhost:3000"]
        }
        return try Array(Set(value.split(separator: ",", omittingEmptySubsequences: false).map { item in
            let origin = try RegistryBaseURL.validated(item.trimmingCharacters(in: .whitespacesAndNewlines), requireHTTPS: production)
            var parts = URLComponents(string: origin)!
            parts.host = parts.host?.lowercased()
            if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) { parts.port = nil }
            return parts.string!
        })).sorted()
    }

    static func isIncidentPath(_ path: String) -> Bool {
        guard let decoded = path.removingPercentEncoding else { return false }
        return decoded == "/api/status/incidents" || decoded.hasPrefix("/api/status/incidents/")
    }

    static func isPublicPath(_ path: String) -> Bool {
        if isIncidentPath(path) { return true }
        guard let decoded = path.removingPercentEncoding else { return false }
        if decoded == "/identifiers" || decoded == "/identifiers/" { return true }
        let parts = decoded.split(separator: "/")
        // Preflight has no matched GET route. Core validates the protocol namespace; reserved roots stay private.
        guard (2...4).contains(parts.count), let scope = try? Scope(String(parts[0])),
              !ReservedScope.isReserved(scope),
              (try? PackageName(parts.count == 2 ? PackageController.strippingJSONExtension(String(parts[1])) : String(parts[1]))) != nil else { return false }
        return true
    }

    func respond(to request: Request, chainingTo next: any Responder) -> EventLoopFuture<Response> {
        guard request.method == .GET || request.method == .OPTIONS,
              Self.isPublicPath(request.url.path) else { return next.respond(to: request) }
        return cors.respond(to: request, chainingTo: next).map { response in
            response.headers.add(name: .vary, value: "Origin")
            if Self.isIncidentPath(request.url.path) {
                response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
            }
            return response
        }
    }
}
