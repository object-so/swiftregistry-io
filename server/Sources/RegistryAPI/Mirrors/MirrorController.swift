import Foundation
import Vapor
import RegistryCore

/// 조직 미러 프로필 CRUD(`/api/orgs/:id/mirrors`, #74). 세션 인증. 인가(쓰기=owner·읽기=멤버)는 스토어가
/// 트랜잭션 내 권위적 DB 읽기로 강제한다 — 컨트롤러는 caller 신원만 전달하고 결과 오류를 problem+json으로 매핑한다.
/// cross-tenant/비인가는 404로 흡수(존재/역할 oracle 방지). 403은 쓰지 않는다. (진단 리포트 엔드포인트는 후속 커밋.)
struct MirrorController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let orgs = routes.grouped(SessionGuard()).grouped("api", "orgs")
        let mirrors = orgs.grouped(":id", "mirrors")
        mirrors.post(use: create)                    // POST   /api/orgs/:id/mirrors            201 (owner)
        mirrors.get(use: list)                       // GET    /api/orgs/:id/mirrors            200 (멤버)
        mirrors.patch(":mirrorId", use: update)      // PATCH  /api/orgs/:id/mirrors/:mirrorId  200 (owner)
        mirrors.delete(":mirrorId", use: remove)     // DELETE /api/orgs/:id/mirrors/:mirrorId  204 (owner)
        orgs.post(":id", "mirror-report", use: report)  // POST /api/orgs/:id/mirror-report     200 (멤버) — no-github-required 진단
    }

    func create(_ req: Request) async throws -> Response {
        let path = req.url.path
        try AuthController.requireJSON(req)
        let actor = try OrgController.actor(req)
        let store = try Self.store(req)
        let orgID = try OrgController.uuidParam(req, "id")
        let body: CreateMirrorRequest
        do { body = try req.content.decode(CreateMirrorRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }
        // 이름은 비어 있지 않고 제어문자가 없어야 한다(감사 subject로 쓰이며, 빈 이름은 사용 불가한 프로필을 만든다).
        guard !body.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !body.name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw RegistryAbort(.unprocessableEntity(detail: "미러 이름이 비어 있거나 제어문자를 포함합니다.", instance: path))
        }
        guard let kind = MirrorKind(rawValue: body.kind) else {
            throw RegistryAbort(.unprocessableEntity(detail: "알 수 없는 미러 종류: '\(body.kind)'(git|registry).", instance: path))
        }
        do {
            let summary = try await store.createMirror(org: orgID, caller: actor.userID,
                                                       name: body.name, kind: kind, upstreamURL: body.upstreamURL)
            let response = Response(status: .created)
            try response.content.encode(MirrorResponse(summary))
            await req.audit(action: "mirror.created", subject: summary.name, detail: "kind=\(kind.rawValue)",
                            organizationID: orgID, organizationLabel: OrgController.orgLabel(actor, orgID),
                            actorUserID: actor.userID, actorLabel: actor.email)
            return response
        } catch let error as MirrorStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    func list(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try OrgController.actor(req)
        let store = try Self.store(req)
        let orgID = try OrgController.uuidParam(req, "id")
        do {
            let mirrors = try await store.listMirrors(org: orgID, caller: actor.userID)
            let response = Response(status: .ok)
            // OpenAPI `Mirror[]` 계약과 일치(organizationID 포함) — MirrorResponse를 그대로 쓴다.
            try response.content.encode(mirrors.map(MirrorResponse.init(_:)))
            return response
        } catch let error as MirrorStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    func update(_ req: Request) async throws -> Response {
        let path = req.url.path
        try AuthController.requireJSON(req)
        let actor = try OrgController.actor(req)
        let store = try Self.store(req)
        let orgID = try OrgController.uuidParam(req, "id")
        let mirrorID = try OrgController.uuidParam(req, "mirrorId")
        let body: UpdateMirrorRequest
        do { body = try req.content.decode(UpdateMirrorRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }
        do {
            let summary = try await store.updateMirror(org: orgID, caller: actor.userID,
                                                       mirrorID: mirrorID, upstreamURL: body.upstreamURL)
            let response = Response(status: .ok)
            try response.content.encode(MirrorResponse(summary))
            await req.audit(action: "mirror.updated", subject: summary.name,
                            organizationID: orgID, organizationLabel: OrgController.orgLabel(actor, orgID),
                            actorUserID: actor.userID, actorLabel: actor.email)
            return response
        } catch let error as MirrorStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    func remove(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try OrgController.actor(req)
        let store = try Self.store(req)
        let orgID = try OrgController.uuidParam(req, "id")
        let mirrorID = try OrgController.uuidParam(req, "mirrorId")
        do {
            try await store.deleteMirror(org: orgID, caller: actor.userID, mirrorID: mirrorID)
            await req.audit(action: "mirror.deleted", subject: mirrorID.uuidString,
                            organizationID: orgID, organizationLabel: OrgController.orgLabel(actor, orgID),
                            actorUserID: actor.userID, actorLabel: actor.email)
            return Response(status: .noContent)
        } catch let error as MirrorStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - POST /api/orgs/:id/mirror-report  (no-github-required 진단, 멤버)

    func report(_ req: Request) async throws -> Response {
        let path = req.url.path
        try AuthController.requireJSON(req)
        let actor = try OrgController.actor(req)
        let store = try Self.store(req)
        let orgID = try OrgController.uuidParam(req, "id")
        let body: MirrorReportRequest
        do { body = try req.content.decode(MirrorReportRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }
        // 제출 URL 정규화 — 파싱 실패는 진단에서 제외하고 별도 보고(무효 URL은 pass를 막는다, 은닉 방지).
        var deps: [RepositoryURL] = []
        var invalid: [String] = []
        for raw in body.dependencies {
            if let url = try? RepositoryURL(raw) { deps.append(url) } else { invalid.append(Self.redactInvalidURL(raw)) }
        }
        do {
            let map = try await store.registryMirrorMap(org: orgID, caller: actor.userID, for: deps)
            let diagnoses = MirrorDiagnostics.evaluate(dependencies: deps, map: map)
            let response = Response(status: .ok)
            try response.content.encode(MirrorReportResponse(diagnoses: diagnoses, invalidURLs: invalid))
            return response
        } catch let error as MirrorStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - helpers

    /// 무효 의존성 URL을 리포트에 담기 전 **자격증명·query·fragment를 제거**한다(대시보드/CI가 표시·로그하므로
    /// `https://token@…`·`…?access_token=…`가 새지 않게 한다, Codex #219). 파싱 불가면 `@` 이전(userinfo)을 통째로 버린다.
    static func redactInvalidURL(_ raw: String) -> String {
        // 문자열 기반(재인코딩 없이) — 자격증명(userinfo)·query·fragment만 제거하고 나머지는 원형 보존.
        var s = raw
        if let cut = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<cut]) }   // 토큰이 붙는 query/fragment 제거
        if let schemeEnd = s.range(of: "://") {
            let afterScheme = s[schemeEnd.upperBound...]
            let authorityEnd = afterScheme.firstIndex(of: "/") ?? afterScheme.endIndex
            if let at = afterScheme[..<authorityEnd].lastIndex(of: "@") {
                s = String(s[..<schemeEnd.upperBound]) + String(afterScheme[afterScheme.index(after: at)...])
            }
        } else if let at = s.firstIndex(of: "@") {
            s = String(s[s.index(after: at)...])   // 스킴 없는 scp 유사(user@host:path) userinfo 제거
        }
        return s
    }

    static func store(_ req: Request) throws -> any MirrorManaging {
        guard let store = req.mirrorStore else {
            req.logger.error("미러 스토어가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        return store
    }

    static func problem(for error: MirrorStoreError, instance: String) -> RegistryProblem {
        switch error {
        case .notFound:
            return .notFound(detail: "미러를 찾을 수 없습니다.", instance: instance)
        case .nameTaken:
            return .conflict(detail: "이미 사용 중인 미러 이름입니다.", instance: instance)
        case .invalidUpstream:
            return .unprocessableEntity(detail: "upstream URL 형식이 올바르지 않습니다(자격증명·부적합 스킴·query/fragment 불가).", instance: instance)
        }
    }
}

// MARK: - DTOs

struct CreateMirrorRequest: Content {
    let name: String
    let kind: String
    let upstreamURL: String
}

struct UpdateMirrorRequest: Content {
    let upstreamURL: String
}

struct MirrorResponse: Content {
    let id: UUID
    let organizationID: UUID
    let name: String
    let kind: String
    let upstreamURL: String
    let createdAt: String?

    init(_ s: MirrorSummary) {
        self.id = s.id; self.organizationID = s.organizationID; self.name = s.name
        self.kind = s.kind.rawValue; self.upstreamURL = s.upstreamURL
        self.createdAt = TokenController.iso8601(s.createdAt)
    }
}

// MARK: 진단 리포트 DTO

struct MirrorReportRequest: Content {
    /// 제출된 의존성 저장소 URL(임의 표기 — 서버가 정규화·판정).
    let dependencies: [String]
}

/// 한 의존성의 진단 항목(계약 status raw value는 #72 `DependencyMirrorStatus`와 동일).
struct MirrorReportItem: Content {
    let repositoryURL: String
    let status: String
    let resolvedScope: String?
    let resolvedName: String?

    init(_ d: DependencyDiagnosis) {
        self.repositoryURL = d.repositoryURL.canonical
        self.status = d.status.rawValue
        self.resolvedScope = d.resolvedScope?.value
        self.resolvedName = d.resolvedName?.value
    }
}

/// no-github-required 진단 리포트. `pass`는 위반 0 **및** 무효 URL 0일 때만 참(무효 URL이 GitHub 의존을 은닉할 수 있어 보수적).
struct MirrorReportResponse: Content {
    let dependencies: [MirrorReportItem]
    let violationCount: Int
    let pass: Bool
    let invalidURLs: [String]

    init(diagnoses: [DependencyDiagnosis], invalidURLs: [String]) {
        self.dependencies = diagnoses.map(MirrorReportItem.init(_:))
        let v = MirrorDiagnostics.violations(diagnoses).count
        self.violationCount = v
        self.pass = v == 0 && invalidURLs.isEmpty
        self.invalidURLs = invalidURLs
    }
}
