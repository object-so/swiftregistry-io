import Vapor
import RegistryCore

enum DashboardCSRF {
    static let header = HTTPHeaders.Name("X-CSRF-Token")

    static func cookieName(production: Bool) -> String { production ? "__Host-swr_csrf" : "swr_csrf" }

    static func validate(_ request: Request, hasher: TokenHasher) throws {
        guard ![.GET, .HEAD, .OPTIONS].contains(request.method) else { return }
        let name = cookieName(production: request.application.environment == .production)
        let values = request.headers[header]
        guard values.count == 1, let cookie = request.cookies[name]?.string,
              TokenHasher.constantTimeEquals(values[0], cookie),
              hasher.verifiesCSRFToken(cookie, sessionToken: request.cookies[SessionCookie.name]?.string ?? "")
        else { throw RegistryAbort(.forbidden(instance: request.url.path)) }
    }

    static func token(hasher: TokenHasher, session: String) -> String {
        // Authenticated parallel requests receive the same token until the session rotates.
        let nonce = session.isEmpty ? hasher.generate().plaintext : hasher.hash("swiftregistry.csrf.nonce:" + session)
        return hasher.csrfToken(sessionToken: session, nonce: nonce)
    }

    static func cookie(token: String, production: Bool, clear: Bool = false) -> HTTPCookies.Value {
        .init(string: clear ? "" : token, maxAge: clear ? 0 : Int(SessionCookie.ttl), path: "/", isSecure: production,
              isHTTPOnly: false, sameSite: .lax)
    }
}

struct DashboardCSRFGuard: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard let hasher = request.application.tokenHasher else {
            throw RegistryAbort(.serviceUnavailable(instance: request.url.path))
        }
        try DashboardCSRF.validate(request, hasher: hasher)
        return try await next.respond(to: request)
    }
}
