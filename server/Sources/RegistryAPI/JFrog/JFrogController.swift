import Vapor
import RegistryCore

struct JFrogController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let root = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id", "integrations", "jfrog")
        root.post(use: create)
        root.get(use: list)
        root.get(":integrationId", use: get)
        root.get(":integrationId", "config", use: config)
        root.patch(":integrationId", use: update)
        root.delete(":integrationId", use: remove)
        root.post(":integrationId", "test-connection", use: testConnection)
        root.post(":integrationId", "sync", use: sync)
        root.get(":integrationId", "sync", use: syncStatus)
    }

    func create(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try Self.decode(JFrogInput.self, req)
            _ = try input.model(org: org)
            let summary = try await store.create(org: org, caller: caller, input: input)
            return try Self.response(JFrogResponse(summary), status: .created)
        }
    }

    func list(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(store.list(org: org, caller: caller).map(JFrogResponse.init))
        }
    }

    func get(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(JFrogResponse(store.get(org: org, caller: caller, id: Self.id(req), ownerOnly: false)))
        }
    }

    func config(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let integration = try await store.get(org: org, caller: caller, id: Self.id(req), ownerOnly: false)
            let connection = try integration.connection()
            return try Self.response(JFrogConfigResponse(
                registries: String(decoding: try JFrogConfigGenerator.registries(for: connection).serialized(), as: UTF8.self),
                credentialHint: JFrogConfigGenerator.credentialHint(for: connection)
            ))
        }
    }

    func update(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try Self.decode(JFrogPatch.self, req)
            // 참조 종류는 부분 수정에서도 명시 검증한다(스토어도 합친 모델을 다시 검증).
            if let reference = input.authReference { _ = try reference.reference() }
            let summary = try await store.update(org: org, caller: caller, id: Self.id(req), input: input)
            return try Self.response(JFrogResponse(summary))
        }
    }

    func remove(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let id = try Self.id(req)
            try await store.delete(org: org, caller: caller, id: id)
            return Response(status: .noContent)
        }
    }

    func testConnection(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let integration = try await store.get(org: org, caller: caller, id: Self.id(req), ownerOnly: true)
            let body = try Self.decode(JFrogProbeRequest.self, req)
            guard let probe = req.application.jfrogProbe else { throw RegistryAbort(.internalServerError(instance: req.url.path)) }
            // 인증 참조는 클라이언트용 이름이다. 서버 환경변수/keychain은 절대 읽지 않는다.
            let result = await probe.probe(baseURL: integration.baseURL, token: body.token)
            let outcome: AuditOutcome
            switch result.status {
            case .ok: outcome = .success
            case .unauthorized, .forbidden, .blocked: outcome = .denied
            case .unreachable, .unexpected: outcome = .failure
            }
            try await Self.audit(req, org: org, action: "jfrog.connection-tested", id: integration.id, outcome: outcome)
            return try Self.response(result)
        }
    }

    func sync(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        return try await perform(req) { store, org, caller in
            let integration = try await store.get(org: org, caller: caller, id: Self.id(req), ownerOnly: true)
            // 실제 동기화 로직은 후속 페이즈로 이월한 placeholder. DB에 상태를 저장하지 않는다.
            let state = try JFrogSyncState.idle.transitioning(to: .queued).transitioning(to: .running).transitioning(to: .stubComplete)
            try await Self.audit(req, org: org, action: "jfrog.sync-requested", id: integration.id, outcome: .requested)
            return try Self.response(JFrogSyncResponse(state: state), status: .accepted)
        }
    }

    func syncStatus(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            _ = try await store.get(org: org, caller: caller, id: Self.id(req), ownerOnly: false)
            return try Self.response(JFrogSyncResponse(state: .idle))
        }
    }

    private func perform(_ req: Request, _ operation: (any JFrogManaging, UUID, UUID) async throws -> Response) async throws -> Response {
        let actor = try OrgController.actor(req)
        let org = try OrgController.uuidParam(req, "id")
        guard let store = req.application.jfrogStoreFactory?(req) else {
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        do { return try await operation(store, org, actor.userID) }
        catch let error as JFrogStoreError {
            let problem: RegistryProblem
            switch error {
            case .notFound: problem = .notFound(detail: "JFrog 통합을 찾을 수 없습니다.", instance: req.url.path)
            case .nameTaken: problem = .conflict(detail: "이미 사용 중인 JFrog 통합 이름입니다.", instance: req.url.path)
            case .invalidInput: problem = .unprocessableEntity(detail: "JFrog 통합 설정이 유효하지 않습니다.", instance: req.url.path)
            }
            throw RegistryAbort(problem)
        }
    }

    private static func id(_ req: Request) throws -> UUID { try OrgController.uuidParam(req, "integrationId") }
    private static func decode<T: Content>(_ type: T.Type, _ req: Request) throws -> T {
        try AuthController.requireJSON(req)
        do { return try req.content.decode(type) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: req.url.path)) }
    }
    private static func response<T: Content>(_ value: T, status: HTTPResponseStatus = .ok) throws -> Response {
        let response = Response(status: status)
        try response.content.encode(value)
        // 세션으로 인증한 조직 데이터(엔드포인트 주소·저장소 이름·인증 참조 이름)다 — 로그아웃 뒤의 브라우저 캐시나
        // 세션 쿠키로 구분하지 않는 중간 캐시에 남지 않게 한다(다른 조직 엔드포인트와 같은 정책).
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return response
    }
    private static func audit(_ req: Request, org: UUID, action: String, id: UUID, outcome: AuditOutcome) async throws {
        let actor = try OrgController.actor(req)
        guard let label = OrgController.orgLabel(actor, org), !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !actor.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let audit = req.auditLog as? any RequiredAuditLogging else {
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        do {
            try await audit.persist(AuditRecord(action: action, subject: id.uuidString, organizationID: org,
                                                organizationLabel: label, actorUserID: actor.userID, actorLabel: actor.email,
                                                ip: AuthGuard.clientIP(req), outcome: outcome))
        } catch {
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
    }
}
