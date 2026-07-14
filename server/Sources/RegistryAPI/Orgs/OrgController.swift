import Foundation
import Vapor
import RegistryCore

/// 조직·멤버십 관리 API(`/api/orgs/*`). 대시보드 동작이므로 **세션 인증**(``SessionGuard`` → `req.authenticatedActor`)을
/// 쓴다. 멤버 변경 인가(owner 전용)·마지막 owner 보호는 ``OrgManaging``(스토어)이 트랜잭션 내 권위적 DB 읽기로
/// 강제한다 — 컨트롤러는 caller 신원(`actor.userID`)만 전달하고 결과 오류를 problem+json으로 매핑한다.
/// cross-tenant/비-owner는 **404**로 흡수한다(존재/역할 oracle 방지). 403은 쓰지 않는다.
struct OrgController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let orgs = routes.grouped(SessionGuard()).grouped("api", "orgs")
        orgs.post(use: create)                                 // POST   /api/orgs                  201
        orgs.get(use: listMine)                                // GET    /api/orgs                  200
        orgs.get(":id", "scopes", use: listScopes)             // GET    /api/orgs/:id/scopes       200
        orgs.get(":id", "packages", use: listPackages)         // GET    /api/orgs/:id/packages     200
        orgs.get(":id", "audit", use: listAudit)               // GET    /api/orgs/:id/audit        200 (owner 전용)
        orgs.post(":id", "members", use: addMember)            // POST   /api/orgs/:id/members      201
        orgs.delete(":id", "members", ":userId", use: removeMember)  // DELETE …/members/:userId    204
        orgs.patch(":id", "members", ":userId", use: changeRole)     // PATCH  …/members/:userId     200
    }

    // MARK: - POST /api/orgs

    func create(_ req: Request) async throws -> Response {
        let path = req.url.path
        try AuthController.requireJSON(req)
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let body: CreateOrgRequest
        do { body = try req.content.decode(CreateOrgRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }

        let summary: OrgSummary
        do {
            summary = try await store.createOrg(name: body.name, slug: body.slug,
                                                ownerUserID: actor.userID, claimScope: body.claimScope ?? false)
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
        let response = Response(status: .created)
        try response.content.encode(OrgResponse(summary))
        await req.audit(action: "org.created", subject: summary.slug,
                        organizationID: summary.id, organizationLabel: summary.slug,
                        actorUserID: actor.userID, actorLabel: actor.email)
        return response
    }

    // MARK: - GET /api/orgs

    func listMine(_ req: Request) async throws -> Response {
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgs = try await store.listOrgsForUser(actor.userID)
        let response = Response(status: .ok)
        try response.content.encode(orgs.map(OrgListItem.init(_:)))
        return response
    }

    // MARK: - GET /api/orgs/:id/scopes

    func listScopes(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        do {
            let scopes = try await store.listScopes(org: orgID, caller: actor.userID)
            let response = Response(status: .ok)
            try response.content.encode(scopes.map(ScopeItem.init(_:)))
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - GET /api/orgs/:id/packages

    func listPackages(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        do {
            let packages = try await store.listPackages(org: orgID, caller: actor.userID)
            let response = Response(status: .ok)
            try response.content.encode(packages.map(OrgPackageItem.init(_:)))
            // 비공개 패키지 이름/visibility가 담기므로 감사 응답과 동일하게 no-store — 로그아웃·
            // 멤버십 변경 후 브라우저/중간 캐시가 이 응답을 재사용하지 않도록 한다(#222 Codex 지적).
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - GET /api/orgs/:id/audit  (owner 전용)

    func listAudit(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        // 페이지네이션(1-base, perPage 1…100 클램프) + 선택 action 필터. 미지/잘못된 쿼리 파라미터는 기본값으로 흡수.
        let page = max(req.query[Int.self, at: "page"] ?? 1, 1)
        let perPage = min(max(req.query[Int.self, at: "perPage"] ?? 50, 1), 100)
        let action = req.query[String.self, at: "action"]
        do {
            let events = try await store.listAuditEvents(org: orgID, caller: actor.userID,
                                                         action: action, page: page, perPage: perPage)
            let response = Response(status: .ok)
            try response.content.encode(events.map(AuditItem.init(_:)))
            // 감사 응답은 owner 전용 민감 데이터(actor 라벨·detail·IP) → 세션 쿠키 대시보드에서 로그아웃/권한상실 후
            // 브라우저·공유 캐시에 남지 않도록 no-store(민감 인증 응답 규약 — AuthController/ReadCachePolicy와 동일).
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - POST /api/orgs/:id/members

    func addMember(_ req: Request) async throws -> Response {
        let path = req.url.path
        try AuthController.requireJSON(req)
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        let body: AddMemberRequest
        do { body = try req.content.decode(AddMemberRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }
        let role = try Self.parseRole(body.role, allowOwner: false, path: path)

        do {
            let member = try await store.addMember(org: orgID, caller: actor.userID, targetUserID: body.userID, role: role)
            let response = Response(status: .created)
            try response.content.encode(MemberResponse(member))
            await req.audit(action: "org.member.added", subject: body.userID.uuidString, detail: "role=\(role.rawValue)",
                            organizationID: orgID, organizationLabel: Self.orgLabel(actor, orgID),
                            actorUserID: actor.userID, actorLabel: actor.email)
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - DELETE /api/orgs/:id/members/:userId

    func removeMember(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        let userID = try Self.uuidParam(req, "userId")
        do {
            try await store.removeMember(org: orgID, caller: actor.userID, targetUserID: userID)
            await req.audit(action: "org.member.removed", subject: userID.uuidString,
                            organizationID: orgID, organizationLabel: Self.orgLabel(actor, orgID),
                            actorUserID: actor.userID, actorLabel: actor.email)
            return Response(status: .noContent)
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - PATCH /api/orgs/:id/members/:userId

    func changeRole(_ req: Request) async throws -> Response {
        let path = req.url.path
        try AuthController.requireJSON(req)
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        let userID = try Self.uuidParam(req, "userId")
        let body: ChangeRoleRequest
        do { body = try req.content.decode(ChangeRoleRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }
        let role = try Self.parseRole(body.role, allowOwner: true, path: path)

        do {
            let (member, changed) = try await store.changeRole(org: orgID, caller: actor.userID, targetUserID: userID, newRole: role)
            let response = Response(status: .ok)
            try response.content.encode(MemberResponse(member))
            // 실제 역할 전이가 있을 때만 감사한다 — 멱등 재시도/중복 제출(같은 역할 PATCH)이 가짜 변경 이력을 남기지 않도록.
            if changed {
                await req.audit(action: "org.member.role_changed", subject: userID.uuidString, detail: "role=\(role.rawValue)",
                                organizationID: orgID, organizationLabel: Self.orgLabel(actor, orgID),
                                actorUserID: actor.userID, actorLabel: actor.email)
            }
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - Helpers

    static func actor(_ req: Request) throws -> AuthenticatedActor {
        guard let actor = req.authenticatedActor else {
            throw RegistryAbort(.unauthorized(detail: "로그인이 필요합니다.", instance: req.url.path))
        }
        return actor
    }

    /// 감사 org FK에 붙일 slug 라벨 — caller(멤버)의 멤버십에서 해석한다(추가 쿼리 없이; label-with-FK 불변식).
    /// 없으면 nil → ``FluentAuditLog``가 org FK를 떨군다(라벨로 귀속 보존).
    static func orgLabel(_ actor: AuthenticatedActor, _ orgID: UUID) -> String? {
        actor.memberships.first { $0.organizationID == orgID }?.slug
    }

    static func store(_ req: Request) throws -> any OrgManaging {
        guard let store = req.orgStore else {
            req.logger.error("조직 스토어가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        return store
    }

    static func uuidParam(_ req: Request, _ name: String) throws -> UUID {
        guard let value = req.parameters.get(name, as: UUID.self) else {
            throw RegistryAbort(.badRequest(detail: "'\(name)'가 UUID 형식이어야 합니다.", instance: req.url.path))
        }
        return value
    }

    /// 역할 문자열 파싱. 미지 값 422. `allowOwner=false`면 owner 부여 금지(추가는 member/admin만 — owner는 승격으로).
    static func parseRole(_ raw: String, allowOwner: Bool, path: String) throws -> MembershipRole {
        guard let role = MembershipRole(rawValue: raw) else {
            throw RegistryAbort(.unprocessableEntity(detail: "알 수 없는 역할: '\(raw)'.", instance: path))
        }
        if role == .owner && !allowOwner {
            throw RegistryAbort(.unprocessableEntity(
                detail: "추가는 member/admin만 가능합니다. owner는 역할 변경으로 승격하세요.", instance: path))
        }
        return role
    }

    static func problem(for error: OrgStoreError, instance: String) -> RegistryProblem {
        switch error {
        case .invalidSlug:
            return .unprocessableEntity(detail: "조직 slug 형식이 올바르지 않습니다.", instance: instance)
        case .slugTaken:
            return .conflict(detail: "이미 사용 중인 slug입니다.", instance: instance)
        case .scopeTaken:
            return .conflict(detail: "이미 점유된 scope입니다.", instance: instance)
        case .notFound:
            return .notFound(detail: "조직을 찾을 수 없습니다.", instance: instance)
        case .memberNotFound:
            return .notFound(detail: "멤버를 찾을 수 없습니다.", instance: instance)
        case .alreadyMember:
            return .conflict(detail: "이미 조직의 멤버입니다.", instance: instance)
        case .lastOwner:
            return .conflict(detail: "마지막 owner는 제거하거나 강등할 수 없습니다.", instance: instance)
        }
    }
}

// MARK: - DTOs

struct CreateOrgRequest: Content {
    let name: String
    let slug: String
    let claimScope: Bool?
}

struct AddMemberRequest: Content {
    let userID: UUID
    let role: String
}

struct ChangeRoleRequest: Content {
    let role: String
}

struct OrgResponse: Content {
    let id: UUID
    let name: String
    let slug: String
    let role: String?
    let claimedScope: String?
    let createdAt: String?

    init(_ s: OrgSummary) {
        self.id = s.id; self.name = s.name; self.slug = s.slug
        self.role = s.role?.rawValue; self.claimedScope = s.claimedScope
        self.createdAt = TokenController.iso8601(s.createdAt)
    }
}

struct OrgListItem: Content {
    let id: UUID
    let name: String
    let slug: String
    let role: String

    init(_ s: OrgMembershipSummary) {
        self.id = s.id; self.name = s.name; self.slug = s.slug; self.role = s.role.rawValue
    }
}

struct MemberResponse: Content {
    let userID: UUID
    let organizationID: UUID
    let role: String
    let createdAt: String?

    init(_ s: MemberSummary) {
        self.userID = s.userID; self.organizationID = s.organizationID
        self.role = s.role.rawValue; self.createdAt = TokenController.iso8601(s.createdAt)
    }
}

struct ScopeItem: Content {
    let name: String
    let createdAt: String?

    init(_ s: ScopeSummary) {
        self.name = s.name; self.createdAt = TokenController.iso8601(s.createdAt)
    }
}

struct OrgPackageItem: Content {
    let scope: String
    let name: String
    let visibility: String
    let createdAt: String?

    init(_ s: PackageSummary) {
        self.scope = s.scope; self.name = s.name
        self.visibility = s.visibility.rawValue; self.createdAt = TokenController.iso8601(s.createdAt)
    }
}

struct AuditItem: Content {
    let id: UUID
    let action: String
    let subject: String
    let actorLabel: String?
    let detail: String?
    let ip: String?
    let createdAt: String?

    init(_ s: AuditSummary) {
        self.id = s.id; self.action = s.action; self.subject = s.subject
        self.actorLabel = s.actorLabel; self.detail = s.detail; self.ip = s.ip
        self.createdAt = TokenController.iso8601(s.createdAt)
    }
}
