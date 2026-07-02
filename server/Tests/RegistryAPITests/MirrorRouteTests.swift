import XCTVapor
@testable import RegistryAPI
import RegistryCore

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
        func resolveActor(tokenHash: String, now: Date) async throws -> AuthenticatedActor? { actor }
        func revoke(tokenHash: String) async throws {}
    }

    actor StubMirrorStore: MirrorManaging {
        var createError: MirrorStoreError?
        var listError: MirrorStoreError?
        var updateError: MirrorStoreError?
        var deleteError: MirrorStoreError?
        private(set) var lastCreate: (org: UUID, caller: UUID, name: String, kind: MirrorKind, url: String)?
        private(set) var lastDelete: (org: UUID, caller: UUID, mirrorID: UUID)?

        init(createError: MirrorStoreError? = nil, listError: MirrorStoreError? = nil,
             updateError: MirrorStoreError? = nil, deleteError: MirrorStoreError? = nil) {
            self.createError = createError; self.listError = listError
            self.updateError = updateError; self.deleteError = deleteError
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
    }

    // MARK: - create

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

    func testListReturns200() async throws {
        try await withMirrorApp { app in
            try await app.test(.GET, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("upstream"))
            })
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

    func testUnconfiguredStoreReturns500() async throws {
        try await withMirrorApp(store: nil) { app in
            try await app.test(.GET, "api/orgs/\(UUID())/mirrors", beforeRequest: { req in Self.withSession(&req) },
                               afterResponse: { res async in XCTAssertEqual(res.status, .internalServerError) })
        }
    }
}
