import Foundation
import RegistryCore
import Vapor

func isOperatorTokenHash(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

enum OperatorCookie {
    static let sessionTTL: TimeInterval = 3600
    static let idleTTL: TimeInterval = 900

    static func sessionName(production: Bool) -> String {
        production ? "__Host-swr_operator_session" : "swr_operator_session"
    }

    static func csrfName(production: Bool) -> String {
        production ? "__Host-swr_operator_csrf" : "swr_operator_csrf"
    }

    static func challengeName(production: Bool) -> String {
        production ? "__Host-swr_operator_challenge" : "swr_operator_challenge"
    }

    static func value(_ token: String, production: Bool, httpOnly: Bool, clear: Bool = false) -> HTTPCookies.Value {
        .init(string: clear ? "" : token, maxAge: clear ? 0 : Int(sessionTTL), path: "/",
              isSecure: production, isHTTPOnly: httpOnly, sameSite: .strict)
    }
}

enum OperatorCSRF {
    private static func audience(_ session: String) -> String { "swiftregistry.operator.csrf:" + session }

    static func token(hasher: TokenHasher, session: String) -> String {
        let nonce = session.isEmpty ? hasher.generate().plaintext : hasher.hash("operator.csrf.nonce:" + session)
        return hasher.csrfToken(sessionToken: audience(session), nonce: nonce)
    }

    static func verifies(_ token: String, hasher: TokenHasher, session: String) -> Bool {
        hasher.verifiesCSRFToken(token, sessionToken: audience(session))
    }

    static func validate(_ request: Request, hasher: TokenHasher) throws {
        guard ![.GET, .HEAD, .OPTIONS].contains(request.method) else { return }
        let production = request.application.environment == .production
        let headers = request.headers["X-CSRF-Token"]
        guard headers.count == 1,
              let cookie = request.cookies[OperatorCookie.csrfName(production: production)]?.string,
              TokenHasher.constantTimeEquals(headers[0], cookie),
              verifies(cookie, hasher: hasher, session: request.cookies[OperatorCookie.sessionName(production: production)]?.string ?? "") else {
            throw RegistryAbort(.forbidden(instance: request.url.path))
        }
    }
}

struct OperatorHostGuard: AsyncMiddleware {
    let origin: OperatorOrigin

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let mutation = ![.GET, .HEAD, .OPTIONS].contains(request.method)
        guard origin.allows(hosts: request.headers[.host], origins: request.headers["Origin"], requiresOrigin: mutation) else {
            throw RegistryAbort(.forbidden(instance: request.url.path))
        }
        return try await next.respond(to: request)
    }
}
