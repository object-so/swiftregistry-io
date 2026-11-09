import Foundation
import Vapor

extension DashboardOrigins {
    static func configured(environment: (String) -> String? = { Environment.get($0) }, production: Bool) throws -> Self? {
        let primary = environment("APP_ORIGIN").flatMap { $0.isEmpty ? nil : $0 }
        let legacy = environment("LEGACY_APP_ORIGIN").flatMap { $0.isEmpty ? nil : $0 }
        let until = environment("LEGACY_APP_ORIGIN_UNTIL").flatMap { $0.isEmpty ? nil : $0 }
        guard let primary else {
            guard legacy == nil, until == nil else { throw Failure.configuration }
            return nil
        }
        func origin(_ raw: String) throws -> URL {
            let validated = try RegistryBaseURL.validated(raw, requireHTTPS: production)
            guard let url = URL(string: validated), let host = url.host else { throw Failure.configuration }
            if url.scheme == "http", !["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased()) {
                throw Failure.configuration
            }
            return url
        }
        let deadline = try until.map(Self.parseDeadline)
        return try Self(primary: origin(primary), legacy: legacy.map(origin), legacyUntil: deadline)
    }
}

private struct DashboardOriginsKey: StorageKey { typealias Value = DashboardOrigins }

extension Application {
    var dashboardOrigins: DashboardOrigins? {
        get { storage[DashboardOriginsKey.self] }
        set { storage[DashboardOriginsKey.self] = newValue }
    }
}

struct LegacyDashboardMiddleware: AsyncMiddleware {
    let origins: DashboardOrigins
    var clock: @Sendable () -> Date = { Date() }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let hosts = request.headers[.host]
        let requestOrigins = request.headers["Origin"]
        guard hosts.contains(where: { origins.usesLegacyHostname(host: $0) }) || requestOrigins.contains(where: { origins.isLegacyOrigin($0) }) else {
            return try await next.respond(to: request)
        }
        guard hosts.count == 1, origins.isLegacy(host: hosts.first),
              requestOrigins.count <= 1, origins.allowsLegacyOrigin(requestOrigins.first, path: request.url.path),
              origins.allowsLegacyRequest(method: request.method.rawValue, path: request.url.path, now: clock()) else {
            let response = ProblemErrorMiddleware.makeResponse(.init(title: "Console migration required", status: 409, instance: request.url.path))
            response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
            response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
            response.headers.add(name: .vary, value: "Cookie")
            return response
        }
        return try await next.respond(to: request)
    }
}
