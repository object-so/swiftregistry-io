import Foundation
import Fluent
import RegistryCore
import Vapor

struct ObservationController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let org = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id")
        org.get("analytics", use: analytics)
        org.get("security", use: security)
        org.get("notifications", use: preferences)
        org.on(.PUT, "notifications", body: .stream, use: savePreferences)
        org.get("webhooks", use: hooks)
        org.on(.POST, "webhooks", body: .stream, use: createHook)
        org.on(.PATCH, "webhooks", ":webhookId", body: .stream, use: updateHook)
        org.delete("webhooks", ":webhookId", use: removeHook)
        org.post("webhooks", ":webhookId", "test", use: testHook)
        org.get("webhooks", ":webhookId", "deliveries", use: deliveries)
    }
    private func perform(_ req: Request, _ operation: (ObservationStore, UUID, UUID) async throws -> Response) async throws -> Response {
        do {
            let response = try await operation(ObservationStore(database: req.db), OrgController.uuidParam(req, "id"), OrgController.actor(req).userID)
            response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
            return response
        } catch OrgStoreError.notFound { throw RegistryAbort(.notFound(instance: req.url.path)) }
        catch is ObservationInputError { throw RegistryAbort(.unprocessableEntity(detail: "입력이 유효하지 않거나 한도를 초과했습니다.", instance: req.url.path)) }
    }
    func analytics(_ req: Request) async throws -> Response {
        let days = req.query[String.self, at: "days"] ?? "30"
        guard let count = Int(days), (1...366).contains(count) else { throw RegistryAbort(.badRequest(detail: "days는 1~366 정수여야 합니다.", instance: req.url.path)) }
        return try await perform(req) { store, org, caller in try await SigningController.response(store.analytics(org: org, caller: caller, days: count)) }
    }
    func security(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in try await SigningController.response(store.security(org: org, caller: caller)) }
    }
    func preferences(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in try await SigningController.response(store.preferences(org: org, caller: caller)) }
    }
    func savePreferences(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(NotificationInput.self, req, maxBytes: 4096)
            return try await SigningController.response(store.setPreferences(org: org, caller: caller, values: input.preferences))
        }
    }
    func hooks(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in try await SigningController.response(store.hooks(org: org, caller: caller)) }
    }
    private func save(_ req: Request, id: UUID?) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(WebhookInput.self, req, maxBytes: 4096)
            guard let tokens = req.application.tokenHasher else { throw RegistryAbort(.serviceUnavailable(instance: req.url.path)) }
            return try await SigningController.response(store.saveHook(org: org, caller: caller, id: id, input: input, tokens: tokens), status: id == nil ? .created : .ok)
        }
    }
    func createHook(_ req: Request) async throws -> Response { try await save(req, id: nil) }
    func updateHook(_ req: Request) async throws -> Response { try await save(req, id: OrgController.uuidParam(req, "webhookId")) }
    func removeHook(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await store.removeHook(org: org, caller: caller, id: OrgController.uuidParam(req, "webhookId")); return Response(status: .noContent)
        }
    }
    func testHook(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await store.testHook(org: org, caller: caller, id: OrgController.uuidParam(req, "webhookId")); return Response(status: .accepted)
        }
    }
    func deliveries(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in try await SigningController.response(store.deliveries(org: org, caller: caller, id: OrgController.uuidParam(req, "webhookId"))) }
    }
}
