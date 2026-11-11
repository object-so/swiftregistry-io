import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// `/api/orgs/*`(조직·멤버십 관리)를 **DB 없이** 검증한다(스텁 OrgManaging + 스텁 세션). owner-only 인가·마지막
/// owner 보호·cross-tenant 격리(404)·입력 검증·fail-closed를 컨트롤러 수준에서 확인한다. 실제 트랜잭션 잠금·경합은
/// FluentOrgStoreTests(DB-게이트)가 검증한다.
final class OrgRouteTests: XCTestCase {
    static func testHasher() -> TokenHasher { try! TokenHasher(pepper: "test-pepper") }
    static let actorUserID = UUID()

    static func actor() -> AuthenticatedActor {
        AuthenticatedActor(userID: actorUserID, email: "me@example.com", name: "Me", memberships: [])
    }

    struct StubAuth: PublishAuthenticator {
        var identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity { identity }
    }
    actor StubSession: SessionManaging {
        let actor: AuthenticatedActor?
        init(actor: AuthenticatedActor?) { self.actor = actor }
        func create(_ record: NewSessionRecord) async throws -> StoredSession {
            StoredSession(id: UUID(), userID: record.userID, expiresAt: record.expiresAt)
        }
        func createForLogin(_ record: NewSessionRecord, expectedPasswordHash: String) async throws -> AuthenticatedActor {
            _ = try await create(record)
            guard let actor = try await resolveActor(tokenHash: record.tokenHash, now: Date()) else { throw SessionStoreError.actorUnavailable }
            return actor
        }
        func resolveActor(tokenHash: String, now: Date) async throws -> AuthenticatedActor? { actor }
        func revoke(tokenHash: String) async throws {}
    }

    actor StubOrgStore: OrgManaging {
        var createError: OrgStoreError?
        var addError: OrgStoreError?
        var removeError: OrgStoreError?
        var changeError: OrgStoreError?
        var scopesError: OrgStoreError?
        var packagesError: OrgStoreError?
        var auditError: OrgStoreError?
        var createTokenAuthError: OrgStoreError?
        var listTokensAuthError: OrgStoreError?
        var revokeTokenAuthError: OrgStoreError?
        var revokeTokenError: TokenStoreError?
        var listMembersError: OrgStoreError?
        private(set) var lastListMembers: (org: UUID, caller: UUID)?
        var changeIsNoOp = false
        private(set) var lastCreateOwner: UUID?
        private(set) var lastListUser: UUID?
        private(set) var lastAdd: (org: UUID, caller: UUID, target: UUID, role: MembershipRole)?
        private(set) var lastRemove: (org: UUID, caller: UUID, target: UUID)?
        private(set) var lastAudit: (org: UUID, caller: UUID, action: String?, page: Int, perPage: Int)?
        private(set) var lastCreateToken: (org: UUID, caller: UUID, name: String, tokenHash: String, scopes: [TokenScope], expiresAt: Date?)?
        private(set) var lastListTokens: (org: UUID, caller: UUID)?
        private(set) var lastRevokeToken: (org: UUID, caller: UUID, tokenID: UUID)?

        init(createError: OrgStoreError? = nil, addError: OrgStoreError? = nil, removeError: OrgStoreError? = nil,
             changeError: OrgStoreError? = nil, scopesError: OrgStoreError? = nil, packagesError: OrgStoreError? = nil,
             auditError: OrgStoreError? = nil, createTokenAuthError: OrgStoreError? = nil,
             listTokensAuthError: OrgStoreError? = nil, revokeTokenAuthError: OrgStoreError? = nil,
             revokeTokenError: TokenStoreError? = nil, changeIsNoOp: Bool = false,
             listMembersError: OrgStoreError? = nil) {
            self.listMembersError = listMembersError
            self.createError = createError; self.addError = addError; self.removeError = removeError
            self.changeError = changeError; self.scopesError = scopesError; self.packagesError = packagesError
            self.auditError = auditError; self.createTokenAuthError = createTokenAuthError; self.changeIsNoOp = changeIsNoOp
            self.listTokensAuthError = listTokensAuthError; self.revokeTokenAuthError = revokeTokenAuthError
            self.revokeTokenError = revokeTokenError
        }
        func createOrg(name: String, slug: String, ownerUserID: UUID, claimScope: Bool) async throws -> OrgSummary {
            lastCreateOwner = ownerUserID
            if let createError { throw createError }
            return OrgSummary(id: UUID(), name: name, slug: slug, role: .owner, claimedScope: claimScope ? slug : nil, createdAt: Date())
        }
        func listOrgsForUser(_ userID: UUID) async throws -> [OrgMembershipSummary] {
            lastListUser = userID
            return [OrgMembershipSummary(id: UUID(), name: "Acme", slug: "acme", role: .owner)]
        }
        func addMember(org: UUID, caller: UUID, targetUserID: UUID, role: MembershipRole) async throws -> MemberSummary {
            lastAdd = (org, caller, targetUserID, role)
            if let addError { throw addError }
            return MemberSummary(userID: targetUserID, organizationID: org, role: role, createdAt: Date())
        }
        func removeMember(org: UUID, caller: UUID, targetUserID: UUID) async throws {
            lastRemove = (org, caller, targetUserID)
            if let removeError { throw removeError }
        }
        func changeRole(org: UUID, caller: UUID, targetUserID: UUID, newRole: MembershipRole) async throws -> (member: MemberSummary, changed: Bool) {
            if let changeError { throw changeError }
            return (MemberSummary(userID: targetUserID, organizationID: org, role: newRole, createdAt: Date()), !changeIsNoOp)
        }
        func listScopes(org: UUID, caller: UUID) async throws -> [ScopeSummary] {
            if let scopesError { throw scopesError }
            return [ScopeSummary(name: "acme", createdAt: Date())]
        }
        func listPackages(org: UUID, caller: UUID) async throws -> [PackageSummary] {
            if let packagesError { throw packagesError }
            return [PackageSummary(id: UUID(uuidString: "58600000-0000-0000-0000-000000000001")!,
                                   scope: "acme", name: "networkkit", visibility: .public, createdAt: Date())]
        }
        func listAuditEvents(org: UUID, caller: UUID, action: String?, page: Int, perPage: Int) async throws -> [AuditSummary] {
            lastAudit = (org, caller, action, page, perPage)
            if let auditError { throw auditError }
            return [AuditSummary(id: UUID(), action: "org.member.added", subject: "s1",
                                 actorLabel: "me@example.com", detail: "role=member", ip: nil, createdAt: Date())]
        }
        var createOwner: UUID? { lastCreateOwner }
        var listUser: UUID? { lastListUser }
        var addArgs: (org: UUID, caller: UUID, target: UUID, role: MembershipRole)? { lastAdd }
        var removeArgs: (org: UUID, caller: UUID, target: UUID)? { lastRemove }
        var auditArgs: (org: UUID, caller: UUID, action: String?, page: Int, perPage: Int)? { lastAudit }
        var createTokenArgs: (org: UUID, caller: UUID, name: String, tokenHash: String, scopes: [TokenScope], expiresAt: Date?)? { lastCreateToken }
        var listTokensArgs: (org: UUID, caller: UUID)? { lastListTokens }
        var revokeTokenArgs: (org: UUID, caller: UUID, tokenID: UUID)? { lastRevokeToken }
        var listMembersArgs: (org: UUID, caller: UUID)? { lastListMembers }

        func createTokenAsOwner(org: UUID, caller: UUID, name: String, tokenHash: String,
                                scopes: [TokenScope], expiresAt: Date?, packages: [TokenPackageCapability]) async throws -> TokenSummary {
            lastCreateToken = (org, caller, name, tokenHash, scopes, expiresAt)
            if let createTokenAuthError { throw createTokenAuthError }
            return TokenSummary(id: UUID(), name: name, scopes: scopes, lastUsedAt: nil, lastUsedIP: nil,
                                expiresAt: expiresAt, revokedAt: nil, createdAt: Date(), packages: packages)
        }
        func listTokensAsOwner(org: UUID, caller: UUID) async throws -> [TokenSummary] {
            lastListTokens = (org, caller)
            if let listTokensAuthError { throw listTokensAuthError }
            return [TokenSummary(id: UUID(), name: "ci-publish", scopes: [.packagePublish], lastUsedAt: nil,
                                 lastUsedIP: nil, expiresAt: nil, revokedAt: nil, createdAt: Date())]
        }
        func listMembersAsOwner(org: UUID, caller: UUID) async throws -> [MemberListing] {
            lastListMembers = (org, caller)
            if let listMembersError { throw listMembersError }
            return [MemberListing(userID: UUID(), email: "owner@example.com", name: "Owner", role: .owner, createdAt: Date())]
        }
        func revokeTokenAsOwner(org: UUID, caller: UUID, tokenID: UUID) async throws {
            lastRevokeToken = (org, caller, tokenID)
            if let revokeTokenAuthError { throw revokeTokenAuthError }
            if let revokeTokenError { throw revokeTokenError }
        }
    }

    private func withOrgApp(
        actor: AuthenticatedActor? = OrgRouteTests.actor(),
        store: (any OrgManaging)? = StubOrgStore(),
        tokenHasher: TokenHasher? = OrgRouteTests.testHasher(),
        auditLog: (any AuditLogging)? = nil,
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.tokenHasher = tokenHasher
            app.sessionStoreFactory = { _ in StubSession(actor: actor) }
            if let store { app.orgStoreFactory = { _ in store } }
            if let auditLog { app.auditLogFactory = { _ in auditLog } }
            try app.register(collection: OrgController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown(); throw error
        }
        try await app.asyncShutdown()
    }

    private static func withSession(_ req: inout XCTHTTPRequest) {
        req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
        req.addCSRF(hasher: testHasher())
    }

    // MARK: - create / list

    func testCreateOrgReturns201AndPassesOwnerUserID() async throws {
        let store = StubOrgStore()
        try await withOrgApp(store: store) { app in
            try await app.test(.POST, "api/orgs", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgRequest(name: "Acme", slug: "acme", claimScope: nil))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .created)
                XCTAssertTrue(res.body.string.contains("\"role\":\"owner\""))
            })
            let owner = await store.createOwner
            XCTAssertEqual(owner, Self.actorUserID, "생성자가 owner로 전달")
        }
    }

    func testCreateOrgNoSessionReturns401() async throws {
        try await withOrgApp(actor: nil) { app in
            try await app.test(.POST, "api/orgs", beforeRequest: { req in
                try req.content.encode(CreateOrgRequest(name: "Acme", slug: "acme", claimScope: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        }
    }

    func testCreateOrgInvalidSlugReturns422() async throws {
        try await withOrgApp(store: StubOrgStore(createError: .invalidSlug)) { app in
            try await app.test(.POST, "api/orgs", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgRequest(name: "Acme", slug: "Bad Slug!", claimScope: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testCreateOrgSlugTakenReturns409() async throws {
        try await withOrgApp(store: StubOrgStore(createError: .slugTaken)) { app in
            try await app.test(.POST, "api/orgs", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgRequest(name: "Acme", slug: "acme", claimScope: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
        }
    }

    func testCreateOrgNonJSONReturns415() async throws {
        try await withOrgApp { app in
            try await app.test(.POST, "api/orgs", beforeRequest: { req in
                Self.withSession(&req)
                req.headers.contentType = .plainText
                req.body = ByteBuffer(string: "x")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
        }
    }

    func testListMineUsesActorUserID() async throws {
        let store = StubOrgStore()
        try await withOrgApp(store: store) { app in
            try await app.test(.GET, "api/orgs", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("acme"))
            })
            let user = await store.listUser
            XCTAssertEqual(user, Self.actorUserID)
        }
    }

    // MARK: - members (owner-only / last-owner / cross-tenant)

    func testAddMemberAsOwnerReturns201WithCorrectArgs() async throws {
        let store = StubOrgStore()
        let org = UUID(); let target = UUID()
        try await withOrgApp(store: store) { app in
            try await app.test(.POST, "api/orgs/\(org)/members", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(AddMemberRequest(userID: target, role: "member"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
            let args = await store.addArgs
            XCTAssertEqual(args?.org, org)
            XCTAssertEqual(args?.caller, Self.actorUserID)
            XCTAssertEqual(args?.target, target)
            XCTAssertEqual(args?.role, .member)
        }
    }

    func testOrgCreateAndMemberAddDoNotDuplicateStoreAudit() async throws {
        // 조직 생성의 필수 감사는 스토어 트랜잭션에 속한다.
        let auditCreate = CapturingAuditLog()
        try await withOrgApp(store: StubOrgStore(), auditLog: auditCreate) { app in
            try await app.test(.POST, "api/orgs", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgRequest(name: "Acme", slug: "acme", claimScope: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
        }
        let created = await auditCreate.first(action: "org.created")
        XCTAssertNil(created, "The store owns the required organization creation event")

        // 멤버 변경 감사는 스토어 트랜잭션의 책임이다 — 컨트롤러에서 중복 기록하지 않는다.
        let auditAdd = CapturingAuditLog()
        let org = UUID(); let target = UUID()
        try await withOrgApp(store: StubOrgStore(), auditLog: auditAdd) { app in
            try await app.test(.POST, "api/orgs/\(org)/members", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(AddMemberRequest(userID: target, role: "member"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
        }
        let added = await auditAdd.first(action: "org.member.added")
        XCTAssertNil(added, "The store owns the required membership event")
    }

    func testRoleChangeDoesNotDuplicateStoreAudit() async throws {
        let audit = CapturingAuditLog()
        let org = UUID(); let target = UUID()
        try await withOrgApp(store: StubOrgStore(), auditLog: audit) { app in
            try await app.test(.PATCH, "api/orgs/\(org)/members/\(target)", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(ChangeRoleRequest(role: "admin"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
        }
        let rec = await audit.first(action: "org.member.role_changed")
        XCTAssertNil(rec, "The store owns the required membership event")
    }

    func testRemoveMemberDoesNotDuplicateStoreAudit() async throws {
        let audit = CapturingAuditLog()
        try await withOrgApp(store: StubOrgStore(), auditLog: audit) { app in
            try await app.test(.DELETE, "api/orgs/\(UUID())/members/\(UUID())", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .noContent) })
        }
        let record = await audit.first(action: "org.member.removed")
        XCTAssertNil(record, "The store owns the required membership event")
    }

    func testNoOpRoleChangeIsNotAudited() async throws {
        // 스토어가 no-op 여부와 원자적 감사를 판정한다. 컨트롤러는 중복 기록하지 않는다.
        let audit = CapturingAuditLog()
        let org = UUID(); let target = UUID()
        try await withOrgApp(store: StubOrgStore(changeIsNoOp: true), auditLog: audit) { app in
            try await app.test(.PATCH, "api/orgs/\(org)/members/\(target)", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(ChangeRoleRequest(role: "admin"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
        }
        let rec = await audit.first(action: "org.member.role_changed")
        XCTAssertNil(rec, "no-op 역할 변경은 감사하지 않는다")
    }

    func testAddMemberNonOwnerReturns404() async throws {
        // 비-owner는 스토어가 notFound를 던지고 컨트롤러가 404로 매핑(역할 oracle 없음).
        try await withOrgApp(store: StubOrgStore(addError: .notFound)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/members", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(AddMemberRequest(userID: UUID(), role: "member"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testAddMemberWithOwnerRoleReturns422() async throws {
        try await withOrgApp { app in
            try await app.test(.POST, "api/orgs/\(UUID())/members", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(AddMemberRequest(userID: UUID(), role: "owner"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testAddMemberUnknownRoleReturns422() async throws {
        try await withOrgApp { app in
            try await app.test(.POST, "api/orgs/\(UUID())/members", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(AddMemberRequest(userID: UUID(), role: "superadmin"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testAddMemberAlreadyMemberReturns409() async throws {
        try await withOrgApp(store: StubOrgStore(addError: .alreadyMember)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/members", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(AddMemberRequest(userID: UUID(), role: "member"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
        }
    }

    func testAddMemberUnknownUserReturns404() async throws {
        try await withOrgApp(store: StubOrgStore(addError: .memberNotFound)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/members", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(AddMemberRequest(userID: UUID(), role: "member"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testRemoveMemberNonUUIDReturns400() async throws {
        try await withOrgApp { app in
            try await app.test(.DELETE, "api/orgs/\(UUID())/members/not-a-uuid", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .badRequest) })
        }
    }

    func testRemoveLastOwnerReturns409() async throws {
        try await withOrgApp(store: StubOrgStore(removeError: .lastOwner)) { app in
            try await app.test(.DELETE, "api/orgs/\(UUID())/members/\(UUID())", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
        }
    }

    func testRemoveMemberSucceedsReturns204() async throws {
        let store = StubOrgStore()
        let org = UUID(); let target = UUID()
        try await withOrgApp(store: store) { app in
            try await app.test(.DELETE, "api/orgs/\(org)/members/\(target)", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .noContent) })
            let args = await store.removeArgs
            XCTAssertEqual(args?.caller, Self.actorUserID)
            XCTAssertEqual(args?.target, target)
        }
    }

    func testChangeRoleDemoteLastOwnerReturns409() async throws {
        try await withOrgApp(store: StubOrgStore(changeError: .lastOwner)) { app in
            try await app.test(.PATCH, "api/orgs/\(UUID())/members/\(UUID())", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(ChangeRoleRequest(role: "member"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
        }
    }

    func testChangeRoleAsMemberReturns404() async throws {
        // 비-owner의 역할 변경 시도 → 스토어 notFound → 404(권한 상승 차단, oracle 없음).
        try await withOrgApp(store: StubOrgStore(changeError: .notFound)) { app in
            try await app.test(.PATCH, "api/orgs/\(UUID())/members/\(UUID())", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(ChangeRoleRequest(role: "owner"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testForeignOrgReturns404Not403() async throws {
        // cross-tenant: 스토어가 notFound → 404(403 아님 — 존재/역할 oracle 방지).
        try await withOrgApp(store: StubOrgStore(scopesError: .notFound)) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/scopes", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testListScopesReturns200() async throws {
        try await withOrgApp { app in
            try await app.test(.GET, "api/orgs/\(UUID())/scopes", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("acme"))
            })
        }
    }

    // MARK: - packages

    func testListPackagesReturns200() async throws {
        try await withOrgApp { app in
            try await app.test(.GET, "api/orgs/\(UUID())/packages", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("networkkit"))
                XCTAssertTrue(res.body.string.contains("\"visibility\":\"public\""))
                // 비공개 패키지 이름/visibility가 담기므로 감사 응답과 동일하게 캐시 금지(#222 Codex 지적).
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
        }
    }

    func testForeignOrgPackagesReturns404Not403() async throws {
        // cross-tenant: 스토어가 notFound → 404(403 아님 — 존재/역할 oracle 방지, scopes와 동일 정책).
        try await withOrgApp(store: StubOrgStore(packagesError: .notFound)) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/packages", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    // MARK: - audit (owner-only / query params)

    func testListAuditReturns200WithItems() async throws {
        try await withOrgApp { app in
            try await app.test(.GET, "api/orgs/\(UUID())/audit", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("org.member.added"))
                let events = (try? JSONSerialization.jsonObject(with: Data(res.body.readableBytesView))) as? [[String: Any]]
                XCTAssertEqual(events?.first?["outcome"] as? String, "unknown",
                               "Legacy summaries must expose an explicit unknown audit outcome")
                // 감사 응답은 민감(actor·IP) → 캐시 금지(Codex #215 F4).
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
        }
    }

    func testAuditItemPreservesKnownOutcome() throws {
        let summary = AuditSummary(id: UUID(), action: "fixture.audit", subject: "fixture", actorLabel: nil,
                                   detail: nil, ip: nil, createdAt: nil, outcome: .denied)
        let data = try JSONEncoder().encode(AuditItem(summary))
        let event = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(event?["outcome"] as? String, "denied")
    }

    func testAuditPageBoundsClampToPreventIntegerOverflow() {
        // Codex #215 F1(P1): page 상한이 없으면 (page-1)*perPage가 Int.max에서 오버플로우→런타임 트랩→서버 중단.
        // 순수 함수라 DB 없이 회귀를 고정한다.
        let huge = FluentOrgStore.auditPageBounds(page: Int.max, perPage: 100)
        XCTAssertEqual(huge.limit, 100)
        XCTAssertGreaterThanOrEqual(huge.offset, 0, "오버플로우/음수 없음")
        XCTAssertLessThanOrEqual(huge.offset, 1_000_000 * 100, "page 상한으로 유한")
        // 정상/경계 케이스
        XCTAssertEqual(FluentOrgStore.auditPageBounds(page: 2, perPage: 10).offset, 10)
        let clampedLow = FluentOrgStore.auditPageBounds(page: 0, perPage: 0)
        XCTAssertEqual(clampedLow.offset, 0)
        XCTAssertEqual(clampedLow.limit, 1, "perPage 최소 1")
        XCTAssertEqual(FluentOrgStore.auditPageBounds(page: -5, perPage: 999).limit, 100, "perPage 상한 100")
    }

    func testListAuditNonOwnerReturns404() async throws {
        // 비-owner(멤버 포함)는 스토어가 notFound → 컨트롤러 404(존재/역할 oracle 없음).
        try await withOrgApp(store: StubOrgStore(auditError: .notFound)) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/audit", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testListAuditPassesPaginationAndActionFilter() async throws {
        let store = StubOrgStore()
        let org = UUID()
        try await withOrgApp(store: store) { app in
            try await app.test(.GET, "api/orgs/\(org)/audit?page=2&perPage=10&action=org.member.added",
                               beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let args = await store.auditArgs
            XCTAssertEqual(args?.org, org)
            XCTAssertEqual(args?.caller, Self.actorUserID)
            XCTAssertEqual(args?.page, 2)
            XCTAssertEqual(args?.perPage, 10)
            XCTAssertEqual(args?.action, "org.member.added")
        }
    }

    func testUnconfiguredStoreReturns500() async throws {
        try await withOrgApp(store: nil) { app in
            try await app.test(.GET, "api/orgs", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .internalServerError) })
        }
    }

    // MARK: - POST /api/orgs/:id/tokens (owner-only 세션 발급, #277)

    func testCreateOrgTokenAsOwnerReturns201WithPlaintextAndOwnerEquivalentDefaultScopes() async throws {
        let org = UUID()
        let store = StubOrgStore()
        try await withOrgApp(store: store) { app in
            try await app.test(.POST, "api/orgs/\(org)/tokens", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgTokenRequest(name: "bootstrap", scopes: nil, expiresAt: nil))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .created)
                let body = res.body.string
                // 평문 토큰이 1회 노출되고(swr_ 접두사), 미지정 시 owner 동등 canonical 전체(orgAdmin 포함 —
                // 이게 없으면 이 토큰만으로는 이후 추가 토큰 발급을 못 한다, #277 핵심 제약)가 기본 발급된다.
                XCTAssertTrue(body.contains("\"token\":\"swr_"))
                XCTAssertTrue(body.contains("org:admin"))
                XCTAssertTrue(body.contains("package:publish"))
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
        }
        // 인가 확인(org/caller)이 store에 원자적으로 전달됐는지(Codex #281 P1 — 별도 사전 체크가 아니라
        // createTokenAsOwner 단일 호출로 인가+삽입이 함께 이뤄져야 TOCTOU 경합이 없다).
        let args = await store.createTokenArgs
        XCTAssertEqual(args?.org, org)
        XCTAssertEqual(args?.caller, Self.actorUserID)
    }

    func testCreateOrgTokenNonOwnerReturns404() async throws {
        // 비-owner(멤버 포함)는 스토어가 notFound → 컨트롤러 404(listAudit과 동일 oracle 방지 원칙).
        try await withOrgApp(store: StubOrgStore(createTokenAuthError: .notFound)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/tokens", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgTokenRequest(name: "bootstrap", scopes: nil, expiresAt: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testCreateOrgTokenMissingPepperIsBlockedBySessionGuardBefore500() async throws {
        // TOKEN_HASH_PEPPER 미설정 시 SessionGuard가 세션 쿠키 해시에도 같은 해셔를 요구하므로 내 핸들러 코드에
        // 도달하기 전 이미 500으로 막힌다(핸들러 자체의 tokenHasher guard는 이 경로에선 도달 불가한 방어 코드).
        try await withOrgApp(store: StubOrgStore(), tokenHasher: nil) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/tokens", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgTokenRequest(name: "bootstrap", scopes: nil, expiresAt: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .internalServerError) })
        }
    }

    func testCreateOrgTokenInvalidNameReturns422() async throws {
        try await withOrgApp(store: StubOrgStore()) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/tokens", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgTokenRequest(name: "", scopes: nil, expiresAt: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testCreateOrgTokenExplicitEmptyScopesReturns422() async throws {
        // 빈 배열은 "미지정"과 다르게 취급해 거부한다 — 조용히 owner 동등 기본 스코프로 새면 안 된다(Codex #281 P2).
        try await withOrgApp(store: StubOrgStore()) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/tokens", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgTokenRequest(name: "bootstrap", scopes: [], expiresAt: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testCreateOrgTokenExplicitNullScopesReturns422() async throws {
        // 명시적 `"scopes": null`은 "필드 자체가 없음"(기본값 적용)과 구분해 거부한다 — Swift Codable의 표준
        // decodeIfPresent는 둘 다 동일하게 nil로 합쳐 owner 동등 최대 권한 기본값으로 조용히 샐 수 있었다
        // (Codex #281 재지적, 커스텀 디코딩의 scopesExplicitlyProvided로 구분).
        try await withOrgApp(store: StubOrgStore()) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/tokens", beforeRequest: { req in
                Self.withSession(&req)
                req.headers.contentType = .json
                req.body = ByteBuffer(string: "{\"name\":\"bootstrap\",\"scopes\":null}")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testCreateOrgTokenWithExplicitNarrowerScopeIsRespected() async throws {
        let store = StubOrgStore()
        try await withOrgApp(store: store) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/tokens", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgTokenRequest(name: "ci-publish", scopes: ["package:publish"], expiresAt: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
            let args = await store.createTokenArgs
            XCTAssertEqual(args?.scopes, [.packagePublish])
        }
    }

    func testCreateOrgTokenDoesNotDuplicateStoreAudit() async throws {
        let audit = CapturingAuditLog()
        let org = UUID()
        try await withOrgApp(store: StubOrgStore(), auditLog: audit) { app in
            try await app.test(.POST, "api/orgs/\(org)/tokens", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateOrgTokenRequest(name: "bootstrap", scopes: nil, expiresAt: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
        }
        let issued = await audit.first(action: "token.issued")
        XCTAssertNil(issued, "The store owns the required token issuance event")
    }

    // MARK: - GET /api/orgs/:id/tokens (owner-only 세션 조회, #222)

    func testListOrgTokensAsOwnerReturns200WithMetadataOnly() async throws {
        let org = UUID()
        let store = StubOrgStore()
        try await withOrgApp(store: store) { app in
            try await app.test(.GET, "api/orgs/\(org)/tokens", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                let body = res.body.string
                // 메타데이터만 노출되고 평문 토큰은 절대 포함되지 않는다.
                XCTAssertTrue(body.contains("ci-publish"))
                XCTAssertFalse(body.contains("\"token\""))
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
        }
        let args = await store.listTokensArgs
        XCTAssertEqual(args?.org, org)
        XCTAssertEqual(args?.caller, Self.actorUserID)
    }

    func testListOrgTokensNonOwnerReturns404() async throws {
        try await withOrgApp(store: StubOrgStore(listTokensAuthError: .notFound)) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/tokens", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    // MARK: - GET /api/orgs/:id/members (owner-only 멤버 목록, #289)

    func testListOrgMembersAsOwnerReturns200WithNoStore() async throws {
        let org = UUID()
        let store = StubOrgStore()
        try await withOrgApp(store: store) { app in
            try await app.test(.GET, "api/orgs/\(org)/members", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("owner@example.com"))
                XCTAssertTrue(res.body.string.contains("\"role\":\"owner\""))
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
        }
        let args = await store.listMembersArgs
        XCTAssertEqual(args?.org, org)
        XCTAssertEqual(args?.caller, Self.actorUserID)
    }

    func testListOrgMembersNonOwnerReturns404() async throws {
        try await withOrgApp(store: StubOrgStore(listMembersError: .notFound)) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/members", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testListOrgMembersWithoutSessionReturns401() async throws {
        try await withOrgApp(actor: nil) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/members") { res async in
                XCTAssertEqual(res.status, .unauthorized)
            }
        }
    }

    // MARK: - DELETE /api/orgs/:id/tokens/:tokenId (owner-only 세션 폐기, #222)

    func testRevokeOrgTokenAsOwnerReturns204() async throws {
        let org = UUID()
        let tokenID = UUID()
        let store = StubOrgStore()
        try await withOrgApp(store: store) { app in
            try await app.test(.DELETE, "api/orgs/\(org)/tokens/\(tokenID)", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .noContent) })
        }
        let args = await store.revokeTokenArgs
        XCTAssertEqual(args?.org, org)
        XCTAssertEqual(args?.caller, Self.actorUserID)
        XCTAssertEqual(args?.tokenID, tokenID)
    }

    func testRevokeOrgTokenNonOwnerReturns404() async throws {
        try await withOrgApp(store: StubOrgStore(revokeTokenAuthError: .notFound)) { app in
            try await app.test(.DELETE, "api/orgs/\(UUID())/tokens/\(UUID())", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testRevokeOrgTokenNotInOrgReturns404() async throws {
        // 토큰이 이 조직 소속이 아니면(cross-tenant) TokenStoreError.notFound → 404(존재 oracle 없음).
        try await withOrgApp(store: StubOrgStore(revokeTokenError: .notFound)) { app in
            try await app.test(.DELETE, "api/orgs/\(UUID())/tokens/\(UUID())", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testRevokeOrgTokenDoesNotDuplicateStoreAudit() async throws {
        let audit = CapturingAuditLog()
        let org = UUID()
        let tokenID = UUID()
        try await withOrgApp(store: StubOrgStore(), auditLog: audit) { app in
            try await app.test(.DELETE, "api/orgs/\(org)/tokens/\(tokenID)", beforeRequest: { req in
                Self.withSession(&req)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .noContent) })
        }
        let revoked = await audit.first(action: "token.revoked")
        XCTAssertNil(revoked, "The store owns the required token revocation event")
    }
}
