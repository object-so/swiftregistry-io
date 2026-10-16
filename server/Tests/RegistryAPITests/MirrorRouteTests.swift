import XCTVapor
@testable import RegistryAPI
import RegistryCore
import RegistryTestSupport

/// `/api/orgs/:id/mirrors`(미러 프로필 CRUD, #74)를 **DB 없이** 검증한다(스텁 MirrorManaging + 스텁 세션).
/// 인가는 스토어가 강제하므로(컨트롤러는 caller 전달·오류 매핑) 여기선 상태코드·problem 매핑·인자 전달·감사를 확인한다.
final class MirrorRouteTests: XCTestCase {
    static func testHasher() -> TokenHasher { try! TokenHasher(pepper: "test-pepper") }
    static let actorUserID = UUID()
    static func actor() -> AuthenticatedActor {
        AuthenticatedActor(userID: actorUserID, email: "me@example.com", name: "Me", memberships: [])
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

    actor StubMirrorStore: MirrorManaging {
        var createError: MirrorStoreError?
        var listError: MirrorStoreError?
        var updateError: MirrorStoreError?
        var deleteError: MirrorStoreError?
        var reportError: MirrorStoreError?
        var reportMap: MirrorMap = MirrorMap()
        private(set) var lastCreate: (org: UUID, caller: UUID, name: String, kind: MirrorKind, url: String)?
        private(set) var lastDelete: (org: UUID, caller: UUID, mirrorID: UUID)?

        init(createError: MirrorStoreError? = nil, listError: MirrorStoreError? = nil,
             updateError: MirrorStoreError? = nil, deleteError: MirrorStoreError? = nil,
             reportError: MirrorStoreError? = nil, reportMap: MirrorMap = MirrorMap()) {
            self.createError = createError; self.listError = listError
            self.updateError = updateError; self.deleteError = deleteError
            self.reportError = reportError; self.reportMap = reportMap
        }
        func registryMirrorMap(org: UUID, caller: UUID, for dependencies: [RepositoryURL]) async throws -> MirrorMap {
            if let reportError { throw reportError }
            return reportMap
        }
        func createMirror(org: UUID, caller: UUID, name: String, kind: MirrorKind, upstreamURL: String) async throws -> MirrorSummary {
            lastCreate = (org, caller, name, kind, upstreamURL)
            if let createError { throw createError }
            return MirrorSummary(id: UUID(), organizationID: org, name: name, kind: kind, upstreamURL: upstreamURL, createdAt: Date())
        }
        func listMirrors(org: UUID, caller: UUID) async throws -> [MirrorSummary] {
            if let listError { throw listError }
            return [MirrorSummary(id: UUID(), organizationID: org, name: "upstream", kind: .registry, upstreamURL: "https://mirror.example.com", createdAt: Date())]
        }
        func updateMirror(org: UUID, caller: UUID, mirrorID: UUID, upstreamURL: String) async throws -> MirrorSummary {
            if let updateError { throw updateError }
            return MirrorSummary(id: mirrorID, organizationID: org, name: "upstream", kind: .git, upstreamURL: upstreamURL, createdAt: Date())
        }
        func deleteMirror(org: UUID, caller: UUID, mirrorID: UUID) async throws {
            lastDelete = (org, caller, mirrorID)
            if let deleteError { throw deleteError }
        }
        var createArgs: (org: UUID, caller: UUID, name: String, kind: MirrorKind, url: String)? { lastCreate }
        var deleteArgs: (org: UUID, caller: UUID, mirrorID: UUID)? { lastDelete }
    }

    private func withMirrorApp(actor: AuthenticatedActor? = MirrorRouteTests.actor(),
                               store: (any MirrorManaging)? = StubMirrorStore(),
                               auditLog: (any AuditLogging)? = nil,
                               _ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.tokenHasher = Self.testHasher()
            app.sessionStoreFactory = { _ in StubSession(actor: actor) }
            if let store { app.mirrorStoreFactory = { _ in store } }
            if let auditLog { app.auditLogFactory = { _ in auditLog } }
            try app.register(collection: MirrorController())
            try await body(app)
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }

    private static func withSession(_ req: inout XCTHTTPRequest) {
        req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
        req.addCSRF(hasher: testHasher())
    }

    // MARK: - create

    func testConfigurationRoutesDoNotDuplicateStoreAudit() async throws {
        let audit = CapturingAuditLog()
        let org = UUID(), mirror = UUID()
        try await withMirrorApp(auditLog: audit) { app in
            try await app.test(.POST, "api/orgs/\(org)/mirrors", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateMirrorRequest(name: "up", kind: "registry", upstreamURL: "https://mirror.example.com"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
            try await app.test(.PATCH, "api/orgs/\(org)/mirrors/\(mirror)", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(UpdateMirrorRequest(upstreamURL: "https://changed.example.com"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            try await app.test(.DELETE, "api/orgs/\(org)/mirrors/\(mirror)", beforeRequest: Self.withSession,
                               afterResponse: { res async in XCTAssertEqual(res.status, .noContent) })
            let events = await audit.all()
            XCTAssertTrue(events.isEmpty)
        }
    }

    func testCreateReturns201AndPassesArgs() async throws {
        let store = StubMirrorStore()
        let org = UUID()
        try await withMirrorApp(store: store) { app in
            try await app.test(.POST, "api/orgs/\(org)/mirrors", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateMirrorRequest(name: "upstream", kind: "registry", upstreamURL: "https://mirror.example.com"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
            let args = await store.createArgs
            XCTAssertEqual(args?.org, org)
            XCTAssertEqual(args?.caller, Self.actorUserID)
            XCTAssertEqual(args?.kind, .registry)
        }
    }

    func testCreateUnknownKindReturns422() async throws {
        try await withMirrorApp { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateMirrorRequest(name: "u", kind: "svn", upstreamURL: "https://x.example.com"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testCreateNonOwnerReturns404() async throws {
        try await withMirrorApp(store: StubMirrorStore(createError: .notFound)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateMirrorRequest(name: "u", kind: "git", upstreamURL: "https://git.example.com/o/r"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testCreateNameTakenReturns409() async throws {
        try await withMirrorApp(store: StubMirrorStore(createError: .nameTaken)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateMirrorRequest(name: "u", kind: "registry", upstreamURL: "https://m.example.com"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
        }
    }

    func testCreateInvalidUpstreamReturns422() async throws {
        try await withMirrorApp(store: StubMirrorStore(createError: .invalidUpstream)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateMirrorRequest(name: "u", kind: "git", upstreamURL: "https://tok@git.example.com/o/r"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testCreateNoSessionReturns401() async throws {
        try await withMirrorApp(actor: nil) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in
                try req.content.encode(CreateMirrorRequest(name: "u", kind: "git", upstreamURL: "https://git.example.com/o/r"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        }
    }

    // MARK: - list / update / delete

    func testListReturns200WithContractShape() async throws {
        try await withMirrorApp { app in
            try await app.test(.GET, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("upstream"))
                // OpenAPI `Mirror` 계약은 organizationID를 required로 두므로 list 응답에도 있어야 한다(Codex #219 F2).
                XCTAssertTrue(res.body.string.contains("organizationID"))
            })
        }
    }

    func testCreateBlankNameReturns422() async throws {
        // blank 이름은 감사 subject를 무효화(감사 누락)하고 사용 불가 프로필을 만든다 → 422(Codex #219 F4).
        try await withMirrorApp { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(CreateMirrorRequest(name: "   ", kind: "git", upstreamURL: "https://git.example.com/o/r"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testForeignOrgListReturns404() async throws {
        try await withMirrorApp(store: StubMirrorStore(listError: .notFound)) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testUpdateReturns200() async throws {
        try await withMirrorApp { app in
            try await app.test(.PATCH, "api/orgs/\(UUID())/mirrors/\(UUID())", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(UpdateMirrorRequest(upstreamURL: "https://new.example.com"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
        }
    }

    func testDeleteReturns204AndPassesArgs() async throws {
        let store = StubMirrorStore()
        let org = UUID(); let mirrorID = UUID()
        try await withMirrorApp(store: store) { app in
            try await app.test(.DELETE, "api/orgs/\(org)/mirrors/\(mirrorID)", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .noContent) })
            let args = await store.deleteArgs
            XCTAssertEqual(args?.mirrorID, mirrorID)
            XCTAssertEqual(args?.caller, Self.actorUserID)
        }
    }

    // MARK: - mirror-report (no-github-required 진단, #73 fixture 통합)

    func testReportPassWhenAllResolved() async throws {
        // #73 공용 fixture — 미러 해소 맵이면 GitHub 3개 resolved, 내부 not_public → 위반 0(pass).
        let store = StubMirrorStore(reportMap: MirrorFixtures.resolvingMirrorMap)
        try await withMirrorApp(store: store) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirror-report", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(MirrorReportRequest(dependencies: MirrorFixtures.dependencies.map(\.canonical)))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"pass\":true"))
                XCTAssertTrue(res.body.string.contains("\"violationCount\":0"))
            })
        }
    }

    func testReportViolationsWhenNoMirror() async throws {
        // 미러 맵 없음 → GitHub 3개 registry_miss(위반), 내부 not_public → 위반 3(pass=false).
        try await withMirrorApp(store: StubMirrorStore(reportMap: MirrorFixtures.emptyMirrorMap)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirror-report", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(MirrorReportRequest(dependencies: MirrorFixtures.dependencies.map(\.canonical)))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"violationCount\":3"))
                XCTAssertTrue(res.body.string.contains("\"pass\":false"))
                XCTAssertTrue(res.body.string.contains("registry_miss"))
            })
        }
    }

    func testReportInvalidURLBlocksPass() async throws {
        // 무효 URL은 invalidURLs로 보고되고 pass를 막는다(은닉 방지).
        try await withMirrorApp(store: StubMirrorStore(reportMap: MirrorFixtures.resolvingMirrorMap)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirror-report", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(MirrorReportRequest(dependencies: ["not a url", "https://github.com/apple/swift-nio"]))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"pass\":false"), "무효 URL이 있으면 pass 아님")
                XCTAssertTrue(res.body.string.contains("not a url"), "무효 URL 보고")
            })
        }
    }

    func testReportRedactsInvalidCredentialURL() async throws {
        // 무효 URL(자격증명 포함)은 redact되어 리포트/로그에 시크릿이 노출되지 않는다(Codex #219 F5).
        try await withMirrorApp(store: StubMirrorStore(reportMap: MirrorFixtures.emptyMirrorMap)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirror-report", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(MirrorReportRequest(dependencies: ["https://user:sekrit@github.com/a/b"]))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertFalse(res.body.string.contains("sekrit"), "자격증명이 리포트에 노출되지 않는다")
                XCTAssertTrue(res.body.string.contains("github.com"), "redact된 형태(host 보존)로 보고")
            })
        }
    }

    func testReportNonMemberReturns404() async throws {
        try await withMirrorApp(store: StubMirrorStore(reportError: .notFound)) { app in
            try await app.test(.POST, "api/orgs/\(UUID())/mirror-report", beforeRequest: { req in
                Self.withSession(&req)
                try req.content.encode(MirrorReportRequest(dependencies: ["https://github.com/apple/swift-nio"]))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
        }
    }

    func testUnconfiguredStoreReturns500() async throws {
        try await withMirrorApp(store: nil) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .internalServerError) })
        }
    }
}
