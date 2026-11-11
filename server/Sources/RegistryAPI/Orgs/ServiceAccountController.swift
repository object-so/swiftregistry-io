import Foundation
import RegistryCore
import Vapor

extension ServiceAccountSummary: Content {}
extension ServiceCredentialSummary: Content {}

struct IssuedServiceCredential: Content, CustomStringConvertible, CustomDebugStringConvertible {
    let credential: ServiceCredentialSummary
    let token: String
    var description: String { "IssuedServiceCredential([REDACTED])" }
    var debugDescription: String { description }
}

struct ServiceAccountController: RouteCollection {
    private struct AccountInput: Content { let name: String }
    private struct AccountUpdate: Content { let name: String?; let disabled: Bool? }
    private struct CredentialInput: Content {
        let scopes: [TokenScope]
        let packages: [ServicePackageCapability]
        let expiresAt: String?
    }
    private struct RotationInput: Content {
        let scopes: [TokenScope]?
        let packages: [ServicePackageCapability]?
        let expiresAt: String?
        let overlapSeconds: Int?
    }

    func boot(routes: any RoutesBuilder) throws {
        let accounts = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id", "service-accounts")
        accounts.get(use: list)
        accounts.on(.POST, body: .stream, use: create)
        accounts.on(.PATCH, ":accountID", body: .stream, use: update)
        accounts.get(":accountID", "credentials", use: credentials)
        accounts.on(.POST, ":accountID", "credentials", body: .stream, use: issue)
        accounts.on(.POST, ":accountID", "credentials", ":credentialID", "rotate", body: .stream, use: rotate)
        accounts.delete(":accountID", "credentials", ":credentialID", use: revoke)
    }

    private func perform(_ req: Request,
                         _ operation: (FluentOrgStore, UUID, UUID) async throws -> Response) async throws -> Response {
        let org = try OrgController.uuidParam(req, "id"), caller = try OrgController.actor(req).userID
        let store = FluentOrgStore(database: req.db, clientIP: AuthGuard.clientIP(req))
        do {
            try await store.requireServiceOwner(org: org, caller: caller)
            let response = try await operation(store, org, caller)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch OrgStoreError.notFound, ServiceManagementError.notFound {
            throw RegistryAbort(.notFound(instance: req.url.path))
        } catch ServiceManagementError.conflict {
            throw RegistryAbort(.conflict(detail: "현재 계정·credential 상태 또는 이름이 요청과 충돌합니다.", instance: req.url.path))
        } catch ServiceManagementError.scopeExpansion {
            throw RegistryAbort(.forbidden(detail: "회전은 기존 scope와 package cap을 확대할 수 없습니다.", instance: req.url.path))
        } catch ServiceManagementError.invalidCapabilities {
            throw RegistryAbort(.unprocessableEntity(detail: "package 범위는 현재 계정 grant와 credential scope 안에서 중복 없이 지정해야 합니다.", instance: req.url.path))
        } catch is ServiceAccountError {
            throw RegistryAbort(.unprocessableEntity(detail: "계정 이름·scope·credential 기간이 유효하지 않습니다.", instance: req.url.path))
        }
    }

    func list(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await SigningController.response(store.serviceAccounts(org: org, caller: caller))
        }
    }

    func create(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(AccountInput.self, req, maxBytes: 1024)
            return try await SigningController.response(store.createServiceAccount(org: org, caller: caller, name: input.name), status: .created)
        }
    }

    func update(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(AccountUpdate.self, req, maxBytes: 1024)
            return try await SigningController.response(store.updateServiceAccount(org: org, caller: caller,
                id: OrgController.uuidParam(req, "accountID"), name: input.name, disabled: input.disabled))
        }
    }

    func credentials(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await SigningController.response(store.serviceCredentials(org: org, caller: caller,
                accountID: OrgController.uuidParam(req, "accountID")))
        }
    }

    func issue(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(CredentialInput.self, req, maxBytes: 16 * 1024)
            let expiresAt = try expiry(input.expiresAt, req)
            guard let hasher = req.application.tokenHasher else { throw RegistryAbort(.serviceUnavailable(instance: req.url.path)) }
            let generated = hasher.generateServiceCredential()
            let summary = try await store.issueServiceCredential(org: org, caller: caller,
                accountID: OrgController.uuidParam(req, "accountID"), tokenHash: generated.hash,
                scopes: input.scopes, packages: input.packages, expiresAt: expiresAt)
            return try SigningController.response(IssuedServiceCredential(credential: summary, token: generated.plaintext), status: .created)
        }
    }

    func rotate(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(RotationInput.self, req, maxBytes: 16 * 1024)
            let expiresAt = try expiry(input.expiresAt, req)
            guard let hasher = req.application.tokenHasher else { throw RegistryAbort(.serviceUnavailable(instance: req.url.path)) }
            let generated = hasher.generateServiceCredential()
            let summary = try await store.rotateServiceCredential(org: org, caller: caller,
                accountID: OrgController.uuidParam(req, "accountID"), credentialID: OrgController.uuidParam(req, "credentialID"),
                tokenHash: generated.hash, scopes: input.scopes, packages: input.packages, expiresAt: expiresAt,
                overlapSeconds: input.overlapSeconds ?? 0)
            return try SigningController.response(IssuedServiceCredential(credential: summary, token: generated.plaintext), status: .created)
        }
    }

    func revoke(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await store.revokeServiceCredential(org: org, caller: caller,
                accountID: OrgController.uuidParam(req, "accountID"), credentialID: OrgController.uuidParam(req, "credentialID"))
            return Response(status: .noContent)
        }
    }

    private func expiry(_ raw: String?, _ req: Request) throws -> Date? {
        guard let raw else { return nil }
        guard let value = TokenController.parseISO8601(raw) else {
            throw RegistryAbort(.unprocessableEntity(detail: "expiresAt은 ISO 8601 형식이어야 합니다.", instance: req.url.path))
        }
        return value
    }
}
