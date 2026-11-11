import Foundation
import RegistryCore
import Vapor

extension PackageGrantSummary: Content {}
extension PackageGrantSubjectSummary: Content {}

struct PackageGrantController: RouteCollection {
    private struct GrantInput: Content { let permission: PackageAccessLevel }

    func boot(routes: any RoutesBuilder) throws {
        let org = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id")
        org.get("package-grant-subjects", use: subjects)
        let grants = org.grouped("packages", ":scope", ":name", "grants")
        grants.get(use: list)
        grants.on(.PUT, ":subjectType", ":subjectID", body: .stream, use: set)
        grants.delete(":subjectType", ":subjectID", use: remove)
    }

    private func perform(_ req: Request,
                         _ operation: (FluentOrgStore, UUID, UUID) async throws -> Response) async throws -> Response {
        let org = try OrgController.uuidParam(req, "id"), caller = try OrgController.actor(req).userID
        let store = FluentOrgStore(database: req.db, clientIP: AuthGuard.clientIP(req))
        do {
            try await store.requirePackageAdministrator(org: org, caller: caller)
            let response = try await operation(store, org, caller)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch OrgStoreError.notFound, PackageGrantStoreError.notFound {
            throw RegistryAbort(.notFound(instance: req.url.path))
        } catch PackageGrantStoreError.invalidIdentifier {
            throw RegistryAbort(.unprocessableEntity(detail: "패키지 식별자가 유효하지 않습니다.", instance: req.url.path))
        }
    }

    func subjects(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await SigningController.response(store.packageGrantSubjects(org: org, caller: caller))
        }
    }

    func list(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await SigningController.response(store.packageGrants(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name")))
        }
    }

    private func subject(_ req: Request) throws -> PackageGrantSubject {
        guard let raw = req.parameters.get("subjectType"), let kind = PackageGrantKind(rawValue: raw) else {
            throw RegistryAbort(.badRequest(detail: "권한 주체 형식이 유효하지 않습니다.", instance: req.url.path))
        }
        return try kind.subject(OrgController.uuidParam(req, "subjectID"))
    }

    func set(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let target = try subject(req)
            let input = try await SigningController.decode(GrantInput.self, req, maxBytes: 1024)
            return try await SigningController.response(store.setPackageGrant(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name"),
                subject: target, permission: input.permission))
        }
    }

    func remove(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await store.removePackageGrant(org: org, caller: caller, scope: req.parameters.require("scope"),
                name: req.parameters.require("name"), subject: subject(req))
            return Response(status: .noContent)
        }
    }
}
