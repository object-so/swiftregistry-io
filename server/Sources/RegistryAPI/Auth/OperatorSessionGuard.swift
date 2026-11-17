import Fluent
import Foundation
import RegistryCore
import Vapor

private struct OperatorActorKey: StorageKey { typealias Value = OperatorActor }

extension Request {
    var operatorActor: OperatorActor? {
        get { storage[OperatorActorKey.self] }
        set { storage[OperatorActorKey.self] = newValue }
    }
}

struct OperatorSessionGuard: AsyncMiddleware {
    let origin: OperatorOrigin

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard let tokens = request.application.tokenHasher else {
            throw RegistryAbort(.serviceUnavailable(instance: request.url.path))
        }
        let mutation = ![.GET, .HEAD, .OPTIONS].contains(request.method)
        guard origin.allows(hosts: request.headers[.host], origins: request.headers["Origin"], requiresOrigin: mutation) else {
            throw RegistryAbort(.forbidden(instance: request.url.path))
        }
        try OperatorCSRF.validate(request, hasher: tokens)
        let name = OperatorCookie.sessionName(production: request.application.environment == .production)
        guard let token = request.cookies[name]?.string, !token.isEmpty,
              let actor = try await OperatorSessionStore(database: request.db, relyingPartyID: origin.relyingPartyID)
                .resolve(tokenHash: tokens.hash(token)) else {
            throw RegistryAbort(.unauthorized(instance: request.url.path))
        }
        do { try OperatorContext.validate(request, actor: actor) }
        catch {
            try await OperatorAuthController.audit(actorID: actor.id, action: "operator.context.denied", outcome: "denied", on: request.db)
            throw error
        }
        request.operatorActor = actor
        return try await next.respond(to: request)
    }
}

enum OperatorContext {
    static let headerName = "X-Operator-Account-ID"

    static func validate(_ request: Request, actor: OperatorActor) throws {
        let values = request.headers[headerName]
        if values.isEmpty, [.GET, .HEAD, .OPTIONS].contains(request.method) { return }
        guard values.count == 1, values[0].utf8.count == 36,
              let expected = UUID(uuidString: values[0]), expected == actor.id else {
            throw RegistryAbort(.unauthorized(instance: request.url.path))
        }
    }
}
