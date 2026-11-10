import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// `/api/tokens` 발급/조회/폐기 엔드포인트를 **DB 없이** 검증한다(스텁 TokenManaging + 스텁 인증기 +
/// 테스트 pepper). 평문 1회 노출·해시만 저장·권한 상승 차단·교차 조직 격리·fail-closed를 라우트 수준에서 확인.
final class TokenRouteTests: XCTestCase {
    private static let orgID = UUID()

    struct StubAuth: PublishAuthenticator {
        var identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity { identity }
    }

    actor StubTokenStore: TokenManaging {
        let listResult: [TokenSummary]
        let createError: TokenStoreError?
        let revokeError: TokenStoreError?
        private(set) var created: [NewTokenRecord] = []
        private(set) var revoked: [(id: UUID, org: UUID)] = []
        private(set) var listed: [UUID] = []

        init(listResult: [TokenSummary] = [], createError: TokenStoreError? = nil, revokeError: TokenStoreError? = nil) {
            self.listResult = listResult
            self.createError = createError
            self.revokeError = revokeError
        }
        func create(_ record: NewTokenRecord) async throws -> TokenSummary {
            if let createError { throw createError }
            created.append(record)
            return TokenSummary(id: UUID(), name: record.name, scopes: record.scopes, lastUsedAt: nil,
                                lastUsedIP: nil, expiresAt: record.expiresAt, revokedAt: nil, createdAt: Date())
        }
        func list(organizationID: UUID) async throws -> [TokenSummary] {
            listed.append(organizationID)   // 컨트롤러가 발급자 org를 전달하는지 검증용 스파이.
            return listResult
        }
        func revoke(id: UUID, organizationID: UUID) async throws {
            if let revokeError { throw revokeError }
            revoked.append((id, organizationID))
        }
        var createdRecords: [NewTokenRecord] { created }
        var revokedCalls: [(id: UUID, org: UUID)] { revoked }
        var listedOrgs: [UUID] { listed }
    }

    static func testHasher() -> TokenHasher { try! TokenHasher(pepper: "test-pepper") }

    static func admin(scopes: [TokenScope] = [.orgAdmin], org: UUID? = orgID) -> PublishIdentity {
        PublishIdentity(organizationID: org, actorLabel: "admin", scopes: scopes)
    }

    private func withTokenApp(
        identity: PublishIdentity,
        store: any TokenManaging = StubTokenStore(),
        hasher: TokenHasher?,
        auditLog: (any AuditLogging)? = nil,
        _ body: (Application, any TokenManaging) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.publishAuthenticatorFactory = { _ in StubAuth(identity: identity) }
            app.tokenStoreFactory = { _ in store }
            app.tokenHasher = hasher
            if let auditLog { app.auditLogFactory = { _ in auditLog } }
            try app.register(collection: TokenController())
            try await body(app, store)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func post(_ app: Application, scopes: [String], name: String = "ci-deploy",
                      expiresAt: String? = nil, bearer: String? = "tok",
                      _ assert: (XCTHTTPResponse) async -> Void) async throws {
        try await app.test(.POST, "api/tokens", beforeRequest: { req in
            if let bearer { req.headers.bearerAuthorization = .init(token: bearer) }
            try req.content.encode(CreateTokenRequest(name: name, scopes: scopes, expiresAt: expiresAt))
        }, afterResponse: { res async in await assert(res) })
    }

    // MARK: - POST 발급

    func testIssueReturnsPlaintextOnceAndStoresHashOnly() async throws {
        let store = StubTokenStore()
        let hasher = Self.testHasher()
        try await withTokenApp(identity: Self.admin(), store: store, hasher: hasher) { app, _ in
            try await app.test(.POST, "api/tokens", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
                try req.content.encode(CreateTokenRequest(name: "ci-deploy", scopes: ["org:admin"], expiresAt: nil))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .created)
                guard let dto = try? res.content.decode(CreatedTokenResponse.self) else {
                    return XCTFail("발급 응답 디코드 실패")
                }
                XCTAssertTrue(dto.token.hasPrefix("swr_"), "평문 토큰은 swr_ 접두사")
                // 응답에 해시 키가 없어야 한다(누설 방지).
                XCTAssertFalse(res.body.string.contains("tokenHash"))
                XCTAssertFalse(res.body.string.contains("token_hash"))
                // 저장된 것은 해시뿐이며, 그 해시는 응답 평문의 peppered 해시와 정확히 일치한다(평문 미저장).
                let records = await store.createdRecords
                XCTAssertEqual(records.count, 1)
                XCTAssertEqual(records.first?.organizationID, Self.orgID)
                XCTAssertEqual(records.first?.scopes, [.orgAdmin])
                XCTAssertEqual(records.first?.tokenHash, hasher.hash(dto.token))
            })
        }
    }

    func testIssueAndRevokeDoNotDuplicateRequiredStoreAudit() async throws {
        let audit = CapturingAuditLog()
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher(), auditLog: audit) { app, _ in
            var tokenID: UUID?
            try await app.test(.POST, "api/tokens", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
                try req.content.encode(CreateTokenRequest(name: "ci-deploy", scopes: ["org:admin"], expiresAt: nil))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .created)
                tokenID = (try? res.content.decode(CreatedTokenResponse.self))?.id
            })
            let id = try XCTUnwrap(tokenID)
            try await app.test(.DELETE, "api/tokens/\(id.uuidString)", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
            })
            // Required audits belong to the store transaction, not the controller.
            let issued = await audit.first(action: "token.issued")
            let revoked = await audit.first(action: "token.revoked")
            XCTAssertNil(issued)
            XCTAssertNil(revoked)
            let leaked = await audit.leaks("swr_")
            XCTAssertFalse(leaked, "감사 로그에 평문 토큰 미포함")
        }
    }

    func testIssueDisabledWithoutHasherReturns503() async throws {
        try await withTokenApp(identity: Self.admin(), hasher: nil) { app, _ in
            try await self.post(app, scopes: ["org:admin"]) { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
            }
        }
    }

    func testIssueByOrglessActorReturns403() async throws {
        try await withTokenApp(identity: Self.admin(org: nil), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"]) { res async in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
    }

    func testIssueLegacyScopeReturns422() async throws {
        try await withTokenApp(identity: Self.admin(scopes: [.admin]), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["write"]) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
    }

    func testIssueEmptyScopesReturns422() async throws {
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: []) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
    }

    func testIssueScopeEscalationReturns403() async throws {
        // 발급자 org:admin은 package:admin을 부여받지 못하므로(scope 계층), package:admin 발급은 403.
        try await withTokenApp(identity: Self.admin(scopes: [.orgAdmin]), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["package:admin"]) { res async in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
    }

    func testIssueBadNameReturns422() async throws {
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"], name: "bad\u{0007}name") { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
    }

    func testIssueResponseIsNoStore() async throws {
        // 평문을 담은 발급 응답은 Cache-Control: no-store여야 한다(시크릿 캐시 방지).
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"]) { res async in
                XCTAssertEqual(res.status, .created)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
        }
    }

    func testIssueWhitespaceOnlyNameReturns422() async throws {
        // 공백만으로 된 이름은 거부(actorLabel이 audit에서 드롭되어 발행 actor 귀속을 잃음).
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"], name: "   ") { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
    }

    func testIssueNameWithUnicodeLineSeparatorsReturns422() async throws {
        // U+2028/U+2029는 controlCharacters가 아니라 newlines다 — audit actorLabel 줄 주입 방지를 위해 거부해야 한다(#158).
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            for bad in ["line\u{2028}sep", "para\u{2029}sep", "next\u{0085}line"] {
                try await self.post(app, scopes: ["org:admin"], name: bad) { res async in
                    XCTAssertEqual(res.status, .unprocessableEntity, "개행 등가 문자 '\(bad)'는 거부되어야 함")
                }
            }
        }
    }

    func testIssueDeduplicatesScopes() async throws {
        let store = StubTokenStore()
        try await withTokenApp(identity: Self.admin(scopes: [.admin]), store: store, hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["package:read", "package:read", "package:publish", "package:read"]) { res async in
                XCTAssertEqual(res.status, .created)
            }
            let records = await store.createdRecords
            XCTAssertEqual(records.first?.scopes, [.packageRead, .packagePublish], "중복 제거 + 순서 보존")
        }
    }

    func testIssueTooManyScopesReturns422() async throws {
        try await withTokenApp(identity: Self.admin(scopes: [.admin]), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: Array(repeating: "package:read", count: 17)) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
    }

    func testIssueAcceptsFractionalSecondExpiry() async throws {
        // 분수초(millisecond) 타임스탬프도 허용해야 한다(코드베이스가 분수초를 emit).
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let future = f.string(from: Date().addingTimeInterval(86_400))
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"], expiresAt: future) { res async in
                XCTAssertEqual(res.status, .created)
            }
        }
    }

    func testIssueGarbageExpiryReturns422() async throws {
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"], expiresAt: "not-a-date") { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
    }

    func testHashCollisionReturns500WithoutOracle() async throws {
        // 해시 충돌(UNIQUE 위반)은 중복 확인 oracle 없이 일반 500으로 매핑된다.
        let store = StubTokenStore(createError: .hashCollision)
        try await withTokenApp(identity: Self.admin(), store: store, hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"]) { res async in
                XCTAssertEqual(res.status, .internalServerError)
                let body = res.body.string.lowercased()
                for oracle in ["duplicate", "unique", "23505", "collision", "hash"] {
                    XCTAssertFalse(body.contains(oracle), "500 본문에 '\(oracle)' 누설 금지")
                }
            }
        }
    }

    func testIssuePastExpiryReturns422() async throws {
        let past = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3600))
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await self.post(app, scopes: ["org:admin"], expiresAt: past) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
    }

    // MARK: - GET 목록

    func testListReturnsMetadataWithoutSecrets() async throws {
        let summary = TokenSummary(id: UUID(), name: "ci", scopes: [.packagePublish], lastUsedAt: nil,
                                   lastUsedIP: "10.0.0.1", expiresAt: nil, revokedAt: Date(), createdAt: Date())
        let store = StubTokenStore(listResult: [summary])
        try await withTokenApp(identity: Self.admin(), store: store, hasher: Self.testHasher()) { app, _ in
            try await app.test(.GET, "api/tokens", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertFalse(res.body.string.contains("swr_"), "목록에 평문 없음")
                XCTAssertFalse(res.body.string.contains("tokenHash"))
                XCTAssertTrue(res.body.string.contains("\"revoked\":true"), "폐기 상태 반영")
            })
            // 컨트롤러가 발급자 조직으로 목록을 스코프하는지 확인(교차 조직 노출 방지).
            let orgs = await store.listedOrgs
            XCTAssertEqual(orgs, [Self.orgID])
        }
    }

    // MARK: - DELETE 폐기

    func testRevokeReturns204AndRecordsOrgScopedCall() async throws {
        let store = StubTokenStore()
        let id = UUID()
        try await withTokenApp(identity: Self.admin(), store: store, hasher: Self.testHasher()) { app, _ in
            try await app.test(.DELETE, "api/tokens/\(id)", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
            })
            let calls = await store.revokedCalls
            XCTAssertEqual(calls.count, 1)
            XCTAssertEqual(calls.first?.id, id)
            XCTAssertEqual(calls.first?.org, Self.orgID)
        }
    }

    func testRevokeUnknownReturns404() async throws {
        let store = StubTokenStore(revokeError: .notFound)
        try await withTokenApp(identity: Self.admin(), store: store, hasher: Self.testHasher()) { app, _ in
            try await app.test(.DELETE, "api/tokens/\(UUID())", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .notFound)
            })
        }
    }

    func testRevokeNonUUIDReturns400() async throws {
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await app.test(.DELETE, "api/tokens/not-a-uuid", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .badRequest)
            })
        }
    }

    // MARK: - 가드(인증/scope)

    func testBasicAdminTokenIsRejectedWhileBearerCanListTokens() async throws {
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await app.test(.GET, "api/tokens", headers: ["Authorization": "Basic dXNlcjp0b2s="]) { res async in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer")
            }
            try await app.test(.GET, "api/tokens", headers: ["Authorization": "Bearer tok"]) { res async in
                XCTAssertEqual(res.status, .ok)
            }
        }
    }

    func testNoBearerReturns401() async throws {
        try await withTokenApp(identity: Self.admin(), hasher: Self.testHasher()) { app, _ in
            try await app.test(.GET, "api/tokens", afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
            })
        }
    }

    func testInsufficientScopeReturns403() async throws {
        // package:read 토큰은 org:admin을 부여받지 못하므로 AuthGuard에서 403.
        try await withTokenApp(identity: Self.admin(scopes: [.packageRead]), hasher: Self.testHasher()) { app, _ in
            try await app.test(.GET, "api/tokens", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .forbidden)
            })
        }
    }
}
