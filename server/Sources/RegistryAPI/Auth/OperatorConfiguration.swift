import Foundation
import Vapor

extension OperatorOrigin {
    static func configured(environment: (String) -> String? = { Environment.get($0) }, production: Bool) throws -> Self? {
        guard let raw = environment("ADMIN_ORIGIN"), !raw.isEmpty else { return nil }
        let value = try Self(raw, production: production)
        for key in ["APP_ORIGIN", "LEGACY_APP_ORIGIN", "REGISTRY_BASE_URL"] {
            guard let raw = environment(key), !raw.isEmpty else { continue }
            let url = try RegistryBaseURL.validated(raw, requireHTTPS: production)
            guard URL(string: url)?.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) != value.relyingPartyID
            else { throw Failure.configuration }
        }
        if let host = environment("PUBLIC_HOST"), !host.isEmpty {
            guard try Self("https://" + host, production: true).relyingPartyID != value.relyingPartyID else { throw Failure.configuration }
        }
        return value
    }

    func usesHostname(_ authority: String) -> Bool {
        guard let parts = URLComponents(string: "https://" + authority), parts.user == nil, parts.password == nil,
              parts.path.isEmpty, parts.query == nil, parts.fragment == nil else { return false }
        return parts.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) == relyingPartyID
    }
}

func configureOperatorAuthentication(_ app: Application, environment: (String) -> String? = { Environment.get($0) }) throws {
    guard let origin = try OperatorOrigin.configured(environment: environment, production: app.environment == .production) else { return }
    app.middleware.use(OperatorRealmMiddleware(origin: origin), at: .beginning)
    try app.register(collection: OperatorAuthController(origin: origin))
}

struct OperatorRealmMiddleware: AsyncMiddleware {
    let origin: OperatorOrigin

    static func isOperatorPath(_ path: String) -> Bool {
        let decoded = path.removingPercentEncoding ?? path
        return decoded == "/api/operator" || decoded.hasPrefix("/api/operator/")
    }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        if Self.isOperatorPath(request.url.path) {
            guard origin.allows(hosts: request.headers[.host], origins: request.headers["Origin"],
                requiresOrigin: ![.GET, .HEAD, .OPTIONS].contains(request.method)) else { return denied(.forbidden, path: request.url.path) }
        } else if request.headers[.host].contains(where: origin.usesHostname) || request.headers["Origin"].contains(origin.origin) {
            return denied(.notFound, path: request.url.path)
        }
        return try await next.respond(to: request)
    }

    private func denied(_ status: HTTPResponseStatus, path: String) -> Response {
        let response = ProblemErrorMiddleware.makeResponse(.init(title: status.reasonPhrase, status: Int(status.code), instance: path))
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        return response
    }
}
