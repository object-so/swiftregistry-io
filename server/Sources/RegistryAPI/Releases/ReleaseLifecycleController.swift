import RegistryCore
import Vapor

extension ReleaseLifecycleState: Content {}

struct ReleaseYankInput: Content {
    let isYanked: Bool
}

struct ReleaseLifecycleController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let release = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id", "packages", ":scope", ":name", "releases", ":version")
        release.get(use: state)
        release.on(.PATCH, body: .stream, use: update)
    }

    func state(_ req: Request) async throws -> Response {
        try await perform(req, update: false)
    }

    func update(_ req: Request) async throws -> Response {
        try await perform(req, update: true)
    }

    private func perform(_ req: Request, update: Bool) async throws -> Response {
        let actor = try OrgController.actor(req)
        let org = try OrgController.uuidParam(req, "id")
        let store = FluentReleaseLifecycleStore(database: req.db, clientIP: AuthGuard.clientIP(req))
        let scope = try req.parameters.require("scope")
        let name = try req.parameters.require("name")
        let version = try req.parameters.require("version")
        do {
            // Check owner and resource before interpreting a streamed mutation body.
            var result = try await store.release(org: org, caller: actor.userID, scope: scope, name: name, version: version)
            if update {
                let tooLarge = RegistryAbort(.payloadTooLarge(detail: "요청 본문이 크기 상한을 초과했습니다.", instance: req.url.path))
                let body: ByteBuffer?
                do { body = try await req.body.collect(max: 1024).get() }
                catch let error as any AbortError where error.status == .payloadTooLarge { throw tooLarge }
                guard (body?.readableBytes ?? 0) <= 1024 else { throw tooLarge }
                try AuthController.requireJSON(req)
                let input: ReleaseYankInput
                do { input = try req.content.decode(ReleaseYankInput.self) }
                catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: req.url.path)) }
                result = try await store.setYanked(org: org, caller: actor.userID, scope: scope, name: name, version: version, isYanked: input.isYanked)
            }
            let response = Response(status: .ok)
            try response.content.encode(result)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch let error as ReleaseLifecycleError {
            switch error {
            case .notFound:
                throw RegistryAbort(.notFound(detail: "릴리스를 찾을 수 없습니다.", instance: req.url.path))
            case .invalidInput:
                throw RegistryAbort(.unprocessableEntity(detail: "릴리스 좌표가 유효하지 않습니다.", instance: req.url.path))
            case .transactionalSQLRequired:
                throw RegistryAbort(.internalServerError(instance: req.url.path))
            }
        }
    }
}
