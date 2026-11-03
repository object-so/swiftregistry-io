import RegistryCore
import Vapor

/// A supplied Authorization header never falls back to a session cookie.
struct MirrorAuthentication: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        if request.headers.contains(name: "Authorization") {
            return try await AuthGuard(require: .mirrorAdmin).respond(to: request, chainingTo: MirrorTenantResponder(next: next))
        }
        return try await SessionGuard().respond(to: request, chainingTo: next)
    }
}
private struct MirrorTenantResponder: AsyncResponder {
    let next: any AsyncResponder
    func respond(to request: Request) async throws -> Response {
        let org = try OrgController.uuidParam(request, "id")
        guard let identity = request.publishIdentity, identity.tokenID != nil, identity.organizationID == org else {
            throw RegistryAbort(.forbidden(detail: "해당 조직의 mirror:admin 토큰이 필요합니다.", instance: request.url.path))
        }
        return try await next.respond(to: request)
    }
}
