import Foundation
import Vapor
import RegistryCore

/// 조직·멤버십 관리 API(`/api/orgs/*`). 대시보드 동작이므로 **세션 인증**(``SessionGuard`` → `req.authenticatedActor`)을
/// 쓴다. 멤버 변경 인가(owner 전용)·마지막 owner 보호는 ``OrgManaging``(스토어)이 트랜잭션 내 권위적 DB 읽기로
/// 강제한다 — 컨트롤러는 caller 신원(`actor.userID`)만 전달하고 결과 오류를 problem+json으로 매핑한다.
/// cross-tenant/비-owner는 **404**로 흡수한다(존재/역할 oracle 방지). 403은 쓰지 않는다.
struct OrgController: RouteCollection {
    private struct PackageBootstrapInput: Content {
        let scope: String
        let name: String
        let visibility: PackageVisibility?
    }

    func boot(routes: any RoutesBuilder) throws {
        let orgs = routes.grouped(SessionGuard()).grouped("api", "orgs")
        orgs.post(use: create)                                 // POST   /api/orgs                  201
        orgs.get(use: listMine)                                // GET    /api/orgs                  200
        orgs.get(":id", "scopes", use: listScopes)             // GET    /api/orgs/:id/scopes       200
        orgs.get(":id", "packages", use: listPackages)         // GET    /api/orgs/:id/packages     200
        orgs.on(.POST, ":id", "packages", body: .stream, use: bootstrapPackage)
        orgs.get(":id", "audit", use: listAudit)               // GET    /api/orgs/:id/audit        200 (owner 전용)
        orgs.post(":id", "tokens", use: createToken)           // POST   /api/orgs/:id/tokens       201 (owner 전용)
        orgs.get(":id", "tokens", use: listTokens)             // GET    /api/orgs/:id/tokens       200 (owner 전용)
        orgs.delete(":id", "tokens", ":tokenId", use: revokeToken)  // DELETE …/tokens/:tokenId       204 (owner 전용)
        orgs.get(":id", "members", use: listMembers)
        orgs.post(":id", "members", use: addMember)            // POST   /api/orgs/:id/members      201
        orgs.delete(":id", "members", ":userId", use: removeMember)  // DELETE …/members/:userId    204
        orgs.patch(":id", "members", ":userId", use: changeRole)     // PATCH  …/members/:userId     200
    }

    func bootstrapPackage(_ req: Request) async throws -> Response {
        let org = try Self.uuidParam(req, "id"), caller = try Self.actor(req).userID
        let store = FluentOrgStore(database: req.db, clientIP: AuthGuard.clientIP(req))
        do {
            try await store.requirePackageAdministrator(org: org, caller: caller)
            let input = try await SigningController.decode(PackageBootstrapInput.self, req, maxBytes: 1024)
            let package = try await store.bootstrapPackage(org: org, caller: caller, scope: input.scope,
                                                          name: input.name, visibility: input.visibility ?? .private)
            let response = Response(status: .created)
            try response.content.encode(package)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: req.url.path))
        } catch PackageBootstrapError.invalidIdentifier {
            throw RegistryAbort(.unprocessableEntity(detail: "패키지 식별자가 유효하지 않습니다.", instance: req.url.path))
        } catch PackageBootstrapError.alreadyExists {
            throw RegistryAbort(.conflict(detail: "이미 등록된 패키지입니다.", instance: req.url.path))
        } catch PublishStoreError.planLimitExceeded {
            throw RegistryAbort(.forbidden(detail: "요금제 한도", instance: req.url.path))
        }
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

    // MARK: - POST /api/orgs/:id/tokens  (owner 전용 — 세션 인증으로 최초 API 토큰 발급, #277)

    /// 세션 인증 owner가 자기 조직의 API 토큰을 발급한다(`TokenController`의 Bearer 전용 `/api/tokens`와 별개 경로).
    /// **#277 배경**: 신규 가입자가 signup→login→조직 생성까지는 세션만으로 되지만, 그 다음 publish용 최초 Bearer
    /// 토큰을 발급받을 방법이 없었다(`/api/tokens`가 Bearer+orgAdmin 전용이라 콜드스타트 불가). 이 라우트가 그 간극을
    /// 메운다 — `TokenController`는 건드리지 않고, `OrgController`가 이미 쓰는 owner 전용 SessionGuard 패턴
    /// (`listAudit`와 동형)으로 별도 진입점을 연다.
    ///
    /// 보안 근거(왜 owner 승격 없이도 안전한가): 세션은 이미 `changeRole`로 owner 승격까지 허용하는 신뢰 경계다 —
    /// owner 동등 스코프의 토큰 발급은 그 신뢰 경계 안에서 **새로운 권한 확장이 아니다**. 유일한 차이는 발급된
    /// 토큰이 HttpOnly 세션 쿠키와 달리 **평문으로 유출 가능한 장수명 자격증명**이라는 점 — 이 트레이드오프는
    /// owner가 실제로 필요로 하는 것(publish 자동화·CI 등)이라 감수한다.
    func createToken(_ req: Request) async throws -> Response {
        let path = req.url.path
        try AuthController.requireJSON(req)
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")

        // SessionGuard가 이미 `tokenHasher` nil을 500으로 막는다(세션 쿠키 해시에도 같은 해셔를 쓰므로) — 여기
        // 도달했다면 항상 non-nil이다. TokenController.create의 "가드 통과 후 예상 상태 없음" 방어 패턴과 동형.
        guard let hasher = req.application.tokenHasher else {
            req.logger.error("SessionGuard 통과 후 tokenHasher가 없습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        let body: CreateOrgTokenRequest
        do { body = try req.content.decode(CreateOrgTokenRequest.self) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: path)) }

        guard TokenController.isValidName(body.name) else {
            throw RegistryAbort(.unprocessableEntity(
                detail: "토큰 이름은 1~100자의 출력 가능한 문자여야 합니다(제어문자·개행 불가).", instance: path))
        }

        // 스코프 미지정(필드 자체가 없음) 시 owner 역할이 허용하는 canonical 전체를 기본값으로 삼는다 — orgAdmin을
        // 반드시 포함해야 이 최초 토큰만으로 이후 추가 토큰 발급(/api/tokens)까지 이어갈 수 있다(TokenController.create의
        // 권한 상승 차단 로직상, packagePublish뿐인 토큰으로는 orgAdmin 토큰을 못 만든다 — #277 핵심 제약).
        // **필드가 존재하되 값이 빈 배열이거나 명시적 null이면 둘 다 "미지정과 다른, 잘못된 명시 지정"으로 간주해
        // 거부한다** — 빈 멀티셀렉트·직렬화 실수·명시적 `"scopes": null`이 조용히 최대 권한(orgAdmin 포함) 기본값으로
        // 새면 안 된다(Codex #281 P2, 이후 null 케이스 재지적으로 확장).
        let requested: [TokenScope]
        if body.scopesExplicitlyProvided {
            guard let raw = body.scopes, !raw.isEmpty else {
                throw RegistryAbort(.unprocessableEntity(
                    detail: "scopes를 빈 배열이나 null로 지정할 수 없습니다(생략하면 기본값이 적용됩니다).", instance: path))
            }
            let parsed = try TokenController.parseCanonicalScopes(raw, path: path)
            for scope in parsed where !Permission.roleGrants(.owner, scope) {
                throw RegistryAbort(.forbidden(
                    detail: "역할 권한을 벗어난 스코프는 발급할 수 없습니다: '\(scope.rawValue)'.", instance: path))
            }
            requested = parsed
        } else {
            // 기본 조직 토큰은 mirror:admin을 포함하지 않는다(명시적으로 요청해야 한다).
            requested = TokenScope.allCases.filter { $0.rawValue.contains(":") && $0 != .mirrorAdmin && Permission.roleGrants(.owner, $0) }
        }

        let expiresAt: Date?
        if let raw = body.expiresAt {
            guard let parsed = TokenController.parseISO8601(raw) else {
                throw RegistryAbort(.unprocessableEntity(detail: "expiresAt은 ISO 8601 형식이어야 합니다.", instance: path))
            }
            guard parsed > Date() else {
                throw RegistryAbort(.unprocessableEntity(detail: "expiresAt은 미래여야 합니다.", instance: path))
            }
            expiresAt = parsed
        } else {
            expiresAt = nil
        }

        // 평문+해시 생성(평문은 응답에 1회만, 저장은 해시만) — TokenController.create와 동일 계약. owner 인가
        // 확인과 삽입은 store가 하나의 트랜잭션으로 원자적으로 묶는다(Codex #281 P1 — TOCTOU 경합 차단).
        let generated = hasher.generate()
        let summary: TokenSummary
        do {
            summary = try await store.createTokenAsOwner(org: orgID, caller: actor.userID, name: body.name,
                                                          tokenHash: generated.hash, scopes: requested, expiresAt: expiresAt, packages: body.packages)
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        } catch let error as TokenStoreError {
            throw RegistryAbort(TokenController.problem(for: error, instance: path))
        } catch {
            req.logger.error("토큰 발급 영속 실패: \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        let dto = CreatedTokenResponse(
            id: summary.id, token: generated.plaintext, name: summary.name,
            scopes: summary.scopes.map(\.rawValue),
            expiresAt: TokenController.iso8601(summary.expiresAt), createdAt: TokenController.iso8601(summary.createdAt),
            packages: summary.packages)
        let response = Response(status: .created)
        try response.content.encode(dto)
        // 평문 토큰을 담은 응답은 절대 캐시하지 않는다(TokenController.create와 동일 계약).
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }

    // MARK: - GET /api/orgs/:id/tokens  (owner 전용, 메타데이터만)

    func listTokens(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        do {
            let summaries = try await store.listTokensAsOwner(org: orgID, caller: actor.userID)
            let response = Response(status: .ok)
            try response.content.encode(summaries.map(TokenMetadataResponse.init(from:)))
            // 평문은 없지만 토큰 이름·스코프도 민감 메타데이터 — createToken/listAudit와 동일하게 no-store.
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

    // MARK: - DELETE /api/orgs/:id/tokens/:tokenId  (owner 전용, 멱등)

    func revokeToken(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        let tokenID = try Self.uuidParam(req, "tokenId")
        do {
            try await store.revokeTokenAsOwner(org: orgID, caller: actor.userID, tokenID: tokenID)
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        } catch let error as TokenStoreError {
            throw RegistryAbort(TokenController.problem(for: error, instance: path))
        }
        return Response(status: .noContent)
    }

    // MARK: - POST /api/orgs/:id/members

    func listMembers(_ req: Request) async throws -> Response {
        let path = req.url.path
        let actor = try Self.actor(req)
        let store = try Self.store(req)
        let orgID = try Self.uuidParam(req, "id")
        do {
            let members = try await store.listMembersAsOwner(org: orgID, caller: actor.userID)
            let response = Response(status: .ok)
            try response.content.encode(members.map(MemberListingResponse.init))
            // 이메일(PII)을 담으므로 listTokens와 동일하게 no-store.
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        } catch let error as OrgStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }
    }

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
            let (member, _) = try await store.changeRole(org: orgID, caller: actor.userID, targetUserID: userID, newRole: role)
            let response = Response(status: .ok)
            try response.content.encode(MemberResponse(member))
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
        case .reservedScope:
            // 구문은 멀쩡하므로 사용자는 이유를 짐작할 수 없다 — 무엇이 문제인지 명시하고,
            // **type 으로 기계 판독**도 가능하게 한다(대시보드가 이 사유를 구별해 안내한다).
            var problem = RegistryProblem.unprocessableEntity(
                detail: "예약된 scope입니다: 레지스트리 루트 경로와 겹쳐 패키지 요청이 라우팅되지 않습니다. 다른 slug를 쓰세요.",
                instance: instance
            )
            problem.type = ReservedScope.problemType
            return problem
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

/// `scopes` 미지정 시 owner 역할이 허용하는 canonical 전체를 기본 발급(#277 부트스트랩). 지정 시 canonical
/// (`package:*`/`org:*`)만 허용하고 caller 역할을 벗어나면 403 — `TokenController.create`와 동형 계약.
// `scopes`는 커스텀 디코딩으로 "필드 자체가 없음"과 "필드가 있고 값이 명시적 null"을 구분한다 — Swift Codable의
// 표준 `decodeIfPresent`는 둘 다 동일하게 nil로 합쳐버려서, 명시적 null이 "미지정"과 똑같이 owner 동등 최대 권한
// 기본값(orgAdmin 포함)으로 조용히 새는 구멍이 있었다(Codex #281 재지적).
struct CreateOrgTokenRequest: Content {
    let name: String
    let scopes: [String]?
    let scopesExplicitlyProvided: Bool
    let expiresAt: String?
    let packages: [TokenPackageCapability]

    private enum CodingKeys: String, CodingKey {
        case name, scopes, expiresAt, packages
    }

    init(name: String, scopes: [String]?, expiresAt: String?, packages: [TokenPackageCapability] = []) {
        self.name = name
        self.scopes = scopes
        self.scopesExplicitlyProvided = scopes != nil
        self.expiresAt = expiresAt
        self.packages = packages
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        scopesExplicitlyProvided = container.contains(.scopes)
        scopes = try container.decodeIfPresent([String].self, forKey: .scopes)
        expiresAt = try container.decodeIfPresent(String.self, forKey: .expiresAt)
        packages = try container.decodeIfPresent([TokenPackageCapability].self, forKey: .packages) ?? []
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(scopes, forKey: .scopes)
        try container.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try container.encode(packages, forKey: .packages)
    }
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

struct MemberListingResponse: Content {
    let userID: UUID
    let email: String
    let name: String
    let role: String
    let createdAt: String?

    init(_ m: MemberListing) {
        self.userID = m.userID; self.email = m.email; self.name = m.name
        self.role = m.role.rawValue; self.createdAt = TokenController.iso8601(m.createdAt)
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
    let id: UUID
    let versionCount: Int
    let latestVersion: String?
    let signed: Bool
    let scope: String
    let name: String
    let visibility: String
    let createdAt: String?

    init(_ s: PackageSummary) {
        id = s.id
        versionCount = s.versionCount; latestVersion = s.latestVersion; signed = s.signed
        self.scope = s.scope; self.name = s.name
        self.visibility = s.visibility.rawValue; self.createdAt = TokenController.iso8601(s.createdAt)
    }
}

struct AuditItem: Content {
    let id: UUID
    let action: String
    let subject: String
    let outcome: AuditOutcome
    let actorLabel: String?
    let detail: String?
    let ip: String?
    let createdAt: String?

    init(_ s: AuditSummary) {
        self.id = s.id; self.action = s.action; self.subject = s.subject
        self.outcome = s.outcome
        self.actorLabel = s.actorLabel; self.detail = s.detail; self.ip = s.ip
        self.createdAt = TokenController.iso8601(s.createdAt)
    }
}

extension PackageBootstrapSummary: Content {}
