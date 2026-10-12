import RegistryCore
import Vapor

struct SigningController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let org = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id")
        let signing = org.grouped("signing")
        // 쓰기 경로의 본문은 경로에서 수집하지 않는다(`.stream`) — 수집 상한의 413 이 owner 확인보다 먼저 나가면
        // 권한 없는 호출자에게 404 대신 413 이 보인다. `decode` 가 권한 확인 뒤에 상한을 두고 수집한다.
        signing.on(.POST, "certificates", body: .stream, use: createCertificate)
        signing.get("certificates", use: listCertificates)
        signing.get("certificates", ":certificateId", use: getCertificate)
        signing.on(.PATCH, "certificates", ":certificateId", body: .stream, use: updateCertificate)
        signing.on(.POST, "trust-roots", body: .stream, use: createTrustRoot)
        signing.get("trust-roots", use: listTrustRoots)
        signing.get("trust-roots", ":trustRootId", use: getTrustRoot)
        signing.delete("trust-roots", ":trustRootId", use: deleteTrustRoot)
        let policy = org.grouped("packages", ":scope", ":name", "signing-policy")
        policy.get(use: signingPolicy)
        policy.on(.PUT, body: .stream, use: updateSigningPolicy)
        policy.delete(use: deleteSigningPolicy)
        org.get("packages", ":scope", ":name", "releases", ":version", "signature", use: releaseSignature)
    }

    func createCertificate(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let (result, replaced) = try await store.createCertificate(org: org, caller: caller, input: await Self.decode(SigningCertificateInput.self, req))
            await Self.audit(req, org: org, action: replaced ? "signing.certificate.bundle_replaced" : "signing.certificate.created",
                             fingerprint: result.fingerprint)
            return try Self.response(result, status: replaced ? .ok : .created)
        }
    }
    func listCertificates(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(store.certificates(org: org, caller: caller, id: nil))
        }
    }
    func getCertificate(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let values = try await store.certificates(org: org, caller: caller, id: OrgController.uuidParam(req, "certificateId"))
            guard let value = values.first else { throw SigningStoreError.notFound }
            return try Self.response(value)
        }
    }
    func updateCertificate(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let input = try await Self.decode(SigningCertificatePatch.self, req, maxBytes: 1024)
            let result = try await store.updateCertificate(org: org, caller: caller, id: OrgController.uuidParam(req, "certificateId"), status: input.status)
            // 감사 기록은 불변이다 — 어떤 상태로 바뀌었는지를 남기지 않으면 이력을 재구성할 수 없다.
            await Self.audit(req, org: org, action: "signing.certificate.status_changed", fingerprint: result.fingerprint, detail: result.status)
            return try Self.response(result)
        }
    }
    func createTrustRoot(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let result = try await store.createTrustRoot(org: org, caller: caller, input: await Self.decode(SigningTrustRootInput.self, req))
            await Self.audit(req, org: org, action: "signing.trust_root.created", fingerprint: result.fingerprint, detail: result.name)
            return try Self.response(result, status: .created)
        }
    }
    func listTrustRoots(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(store.trustRoots(org: org, caller: caller, id: nil))
        }
    }
    func getTrustRoot(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let values = try await store.trustRoots(org: org, caller: caller, id: OrgController.uuidParam(req, "trustRootId"))
            guard let value = values.first else { throw SigningStoreError.notFound }
            return try Self.response(value)
        }
    }
    func deleteTrustRoot(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let result = try await store.deleteTrustRoot(org: org, caller: caller, id: OrgController.uuidParam(req, "trustRootId"))
            await Self.audit(req, org: org, action: "signing.trust_root.deleted", fingerprint: result.fingerprint, detail: result.name)
            return Response(status: .noContent)
        }
    }
    func signingPolicy(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(SigningPolicyResponse(store.signingPolicy(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name"))))
        }
    }
    func updateSigningPolicy(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let scope = try req.parameters.require("scope")
            let name = try req.parameters.require("name")
            // 없는 패키지는 본문 해석보다 먼저 404 로 감춘다. 쓰기는 자기 트랜잭션에서 다시 확인한다.
            _ = try await store.signingPolicy(org: org, caller: caller, scope: scope, name: name)
            let policy = try await store.updateSigningPolicy(org: org, caller: caller, scope: scope, name: name,
                input: await Self.decode(SigningPolicyInput.self, req, maxBytes: 16 * 1024))
            await Self.audit(req, org: org, action: "signing.policy.updated", fingerprint: Self.packageSubject(scope, name),
                             detail: SigningPolicyInput(policy).auditDetail)
            return try Self.response(SigningPolicyResponse(policy))
        }
    }
    func deleteSigningPolicy(_ req: Request) async throws -> Response {
        try await perform(req, write: true) { store, org, caller in
            let scope = try req.parameters.require("scope")
            let name = try req.parameters.require("name")
            let previous = try await store.deleteSigningPolicy(org: org, caller: caller, scope: scope, name: name)
            await Self.audit(req, org: org, action: "signing.policy.deleted", fingerprint: Self.packageSubject(scope, name),
                             detail: previous.map { SigningPolicyInput($0).auditDetail })
            let response = Response(status: .noContent)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        }
    }

    func releaseSignature(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            try await Self.response(store.releaseSignature(org: org, caller: caller,
                                                          scope: req.parameters.require("scope"), name: req.parameters.require("name"),
                                                          version: req.parameters.require("version")))
        }
    }

    /// - Parameter write: owner 전용 작업이면 true. `operation` 은 본문·하위 경로 값을 해석하므로, 그 전에 권한을 확인한다 —
    ///   권한 없는 호출자에게는 입력이 맞든 틀리든 404 가 나간다.
    private func perform(_ req: Request, write: Bool = false,
                         _ operation: (any SigningManaging, UUID, UUID) async throws -> Response) async throws -> Response {
        let actor = try OrgController.actor(req)
        let org = try OrgController.uuidParam(req, "id")
        guard let store = req.application.signingStoreFactory?(req) else { throw RegistryAbort(.internalServerError(instance: req.url.path)) }
        do {
            try await store.requireAccess(org: org, caller: actor.userID, write: write)
            return try await operation(store, org, actor.userID)
        }
        catch let error as SigningStoreError {
            let problem: RegistryProblem
            switch error {
            case .notFound: problem = .notFound(detail: "서명 리소스를 찾을 수 없습니다.", instance: req.url.path)
            case .conflict: problem = .conflict(detail: "이미 등록된 인증서 또는 신뢰 루트입니다.", instance: req.url.path)
            case .invalidInput: problem = .unprocessableEntity(detail: "서명 관리 입력이 유효하지 않습니다.", instance: req.url.path)
            case .limitExceeded: problem = .unprocessableEntity(detail: "서명 관리 항목의 수 상한을 넘었습니다.", instance: req.url.path)
            }
            throw RegistryAbort(problem)
        }
    }
    private static func decode<T: Content>(_ type: T.Type, _ req: Request, maxBytes: Int = 128 * 1024) async throws -> T {
        // 이미 수집된 본문(테스트·내부 전달)은 `collect(max:)` 가 상한을 보지 않고 돌려주므로 크기를 직접 확인한다.
        let tooLarge = RegistryAbort(.payloadTooLarge(detail: "요청 본문이 크기 상한을 초과했습니다.", instance: req.url.path))
        let body: ByteBuffer?
        do { body = try await req.body.collect(max: maxBytes).get() }
        catch let error as any AbortError where error.status == .payloadTooLarge { throw tooLarge }
        guard (body?.readableBytes ?? 0) <= maxBytes else { throw tooLarge }
        try AuthController.requireJSON(req)
        do { return try req.content.decode(type) }
        catch let error as SigningStoreError { throw error }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: req.url.path)) }
    }
    /// 경로의 scope·name 은 대소문자를 가리지 않으므로, 감사 주체는 저장소가 찾은 정규형으로 적는다.
    private static func packageSubject(_ scope: String, _ name: String) -> String {
        guard let scope = try? Scope(scope), let name = try? PackageName(name) else { return "\(scope)/\(name)" }
        return "\(scope.value)/\(name.value)"
    }
    private static func response<T: Content>(_ value: T, status: HTTPResponseStatus = .ok) throws -> Response {
        let response = Response(status: status)
        try response.content.encode(value)
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return response
    }
    private static func audit(_ req: Request, org: UUID, action: String, fingerprint: String, detail: String? = nil) async {
        guard let actor = try? OrgController.actor(req) else { return }
        await req.audit(action: action, subject: fingerprint, detail: detail,
                        organizationID: org, organizationLabel: OrgController.orgLabel(actor, org),
                        actorUserID: actor.userID, actorLabel: actor.email)
    }
}
