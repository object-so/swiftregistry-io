import Fluent
import Foundation
import RegistryCore
import Vapor

private struct InvitationMailSenderKey: StorageKey { typealias Value = any MailSending }
extension Application {
    var invitationMailSender: (any MailSending)? {
        get { storage[InvitationMailSenderKey.self] }
        set { storage[InvitationMailSenderKey.self] = newValue }
    }
}

struct InvitationController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let api = routes.grouped(AccountSecurityBoundary(), SessionGuard()).grouped("api")
        api.post("orgs", ":id", "invitations", use: create)
        api.get("orgs", ":id", "invitations", use: list)
        api.delete("orgs", ":id", "invitations", ":invitationID", use: cancel)
        api.post("invitations", "accept", use: accept)
        api.patch("orgs", ":id", use: rename)
        api.delete("orgs", ":id", use: delete)
    }
    struct Create: Content { let email: String; let role: String; let locale: String? }
    struct Created: Content { let invitation: InvitationSummary; let delivered: Bool }
    struct Accept: Content { let token: String }
    struct Rename: Content { let name: String }
    struct Delete: Content { let confirmSlug: String }

    func create(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Create.self)
        let locale = body.locale ?? "ko"
        guard ["ko", "en", "ja"].contains(locale), let hasher = req.application.tokenHasher else { throw Abort(.unprocessableEntity) }
        let token = hasher.generate()
        let row = try await InvitationStore(database: req.db).create(org: id(req), caller: OrgController.actor(req).userID,
            email: body.email, role: body.role, tokenHash: token.hash)
        var delivered = false
        if let sender = req.application.invitationMailSender {
            // Same origin validation as account recovery; fragments keep tokens out of HTTP request logs.
            if let origin = Environment.get("APP_ORIGIN"),
               (try? AccountActionLinks(appOrigin: origin, production: req.application.environment == .production)) != nil,
               let validated = try? RegistryBaseURL.validated(origin, requireHTTPS: req.application.environment == .production),
               var components = URLComponents(string: validated) {
                components.path = "/\(locale)/invite"; components.fragment = "token=" + token.plaintext
                if let link = components.url {
                    do { try await sender.send(to: row.email, subject: "[Swift Registry] Organization invitation", text: "This invitation can be used once within 7 days.\n\n" + link.absoluteString); delivered = true }
                    catch { req.logger.warning("Invitation delivery failed") }
                }
            }
        }
        let response = Response(status: .created)
        try response.content.encode(Created(invitation: row, delivered: delivered))
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }
    func list(_ req: Request) async throws -> [InvitationSummary] {
        try await InvitationStore(database: req.db).list(org: id(req), caller: OrgController.actor(req).userID)
    }
    func cancel(_ req: Request) async throws -> HTTPStatus {
        guard let raw = req.parameters.get("invitationID"), let invitationID = UUID(uuidString: raw) else { throw Abort(.badRequest) }
        try await InvitationStore(database: req.db).cancel(org: id(req), caller: OrgController.actor(req).userID, invitationID: invitationID)
        return .noContent
    }
    func accept(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Accept.self)
        guard body.token.utf8.count <= 256, let hasher = req.application.tokenHasher else { throw Abort(.badRequest) }
        try await InvitationStore(database: req.db).accept(userID: OrgController.actor(req).userID, tokenHash: hasher.hash(body.token))
        return .noContent
    }
    func rename(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Rename.self)
        try await InvitationStore(database: req.db).rename(org: id(req), caller: OrgController.actor(req).userID, name: body.name)
        return .noContent
    }
    func delete(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        let body = try req.content.decode(Delete.self)
        try await InvitationStore(database: req.db).delete(org: id(req), caller: OrgController.actor(req).userID, confirmSlug: body.confirmSlug)
        return .noContent
    }
    private func id(_ req: Request) throws -> UUID {
        guard let value = req.parameters.get("id"), let id = UUID(uuidString: value) else { throw Abort(.badRequest) }
        return id
    }
}
