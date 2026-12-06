import Fluent
import FluentPostgresDriver
import SQLKit
import XCTVapor
@testable import RegistryAPI
import RegistryCore

/// (#183 Part1) private read **거부 감사**(`package.read.denied`)를 DB 없이 검증한다. 핵심 불변식:
/// - **인증된** 요청이 존재하는 private를 미인가로 거부당하면 감사(와이어는 404 그대로).
/// - **익명/무효 토큰**은 감사하지 않는다(스캔·프로브 노이즈·볼륨 배제).
/// - **실제 부재**(어떤 인가로도 없음)는 감사하지 않는다(허위 deny 방지).
/// - **인가된 성공**(owner 토큰)은 deny 감사가 없다.
/// allow 감사는 이슈 권고(볼륨↑·비활성 기본)대로 이 PR 범위 밖이다.
final class ReadDenyAuditRouteTests: XCTestCase {
    private static let registryAccept = "application/vnd.swift.registry.v1+json"
    private static let ownerOrg = UUID()
    private static let otherOrg = UUID()
    private static let otherUser = UUID()
    private static let ownerToken = UUID()
    private static let otherToken = UUID()
    /// 감사 actorLabel — 토큰 **이름**(비밀 아님)을 모델링한다. bearer 시크릿 문자열과 무관해야 누출 검증이 유효하다.
    private static let tokenLabel = "acme-ci-token"
    /// private 패키지 소유 org slug(감사 귀속 라벨) — deny 이벤트가 이 org 감사 피드에 노출되도록.
    private static let ownerSlug = "acme-org"

    /// org 토큰 → `package:read` 신원(감사 라벨·userID 포함). 무등록 토큰은 invalidToken → 미들웨어가 익명 처리.
    private struct StubReadAuthenticator: PublishAuthenticator {
        let tokenToOrg: [String: UUID]
        var actorLabel: String? = ReadDenyAuditRouteTests.tokenLabel
        var userID: UUID? = ReadDenyAuditRouteTests.otherUser
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity {
            guard let org = tokenToOrg[bearer] else { throw AuthError.invalidToken }
            let tokenID = org == ReadDenyAuditRouteTests.ownerOrg ? ReadDenyAuditRouteTests.ownerToken : ReadDenyAuditRouteTests.otherToken
            return PublishIdentity(tokenID: tokenID, userID: userID,
                                   organizationID: org, actorLabel: actorLabel,
                                   scopes: [.packageRead])
        }
    }

    /// public 1개 + private "acme/secret"(ownerOrg 소유) 1개.
    private static var query: InMemoryPackageQuery {
        let release = InMemoryPackageQuery.ReleaseFixture(
            version: "1.0.0", isYanked: false, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceArchive: ArtifactDigest(sha256Hex: String(repeating: "a", count: 64), byteSize: 3),
            sourceArchiveStorageKey: "acme/secret/1.0.0/source-archive.zip",
            manifests: [.init(swiftToolsVersion: nil, filename: "Package.swift", content: "// swift-tools-version:5.9")],
            signing: .init(signatureBase64Encoded: "Zml4dHVyZQ==", signatureFormat: "cms-1.0.0")
        )
        return InMemoryPackageQuery(packages: [
            .init(scope: "demo", name: "public-pkg", canonicalURL: "github.com/demo/public-pkg",
                  releases: [release], visibility: .public),
            .init(scope: "acme", name: "secret", canonicalURL: "github.com/acme/secret",
                  releases: [release], visibility: .private, ownerOrganizationID: ownerOrg,
                  ownerOrganizationSlug: ownerSlug, authorizedPrincipals: [.token(tokenID: ownerToken, organizationID: ownerOrg)]),
        ])
    }

    private func withReadApp(environment: Environment = .testing, tokenToOrg: [String: UUID] = [:], failingAudit: Bool = false, configureAudit: Bool = true, actorLabel: String? = ReadDenyAuditRouteTests.tokenLabel,
                             _ body: (Application, CapturingAuditLog) async throws -> Void) async throws {
        let audit = CapturingAuditLog()
        let app = try await Application.make(environment)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.packageQueryFactory = { _ in Self.query }
            app.registryBaseURL = "https://registry.test"
            app.transferLedgerFactory = { _ in StubTransferLedger() }
            app.artifactStoreFactory = { _ in
                SourceArchiveRouteTests.StubArtifactStore(objects: ["acme/secret/1.0.0/source-archive.zip": [1, 2, 3]])
            }
            app.publishAuthenticatorFactory = { _ in StubReadAuthenticator(tokenToOrg: tokenToOrg, actorLabel: actorLabel) }
            if configureAudit {
                app.auditLogFactory = { _ in
                    if failingAudit { return FailingRequiredAuditLog() }
                    return audit
                }
            }
            let registry = RegistryRouting.group(app)
            let readRoutes = registry.grouped(ReadCachePolicyMiddleware(), ReadIdentityMiddleware())
            try readRoutes.register(collection: PackageController())
            try readRoutes.register(collection: ManifestController())
            try await body(app, audit)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private static let swiftAccept = "application/vnd.swift.registry.v1+swift"
    private var acceptHeaders: HTTPHeaders { ["Accept": Self.registryAccept] }
    private func bearerHeaders(_ token: String) -> HTTPHeaders {
        ["Accept": Self.registryAccept, "Authorization": "Bearer \(token)"]
    }
    /// 매니페스트(`Package.swift`) 라우트는 swift 표현을 요구한다(SE-0292 §4.3).
    private func swiftBearerHeaders(_ token: String) -> HTTPHeaders {
        ["Accept": Self.swiftAccept, "Authorization": "Bearer \(token)"]
    }

    private struct FailingRequiredAuditLog: RequiredAuditLogging {
        func record(_ record: AuditRecord) async {}
        func persist(_ record: AuditRecord) async throws { throw Abort(.internalServerError) }
    }

    func testDeniedReadFailsClosedWhenRequiredAuditInsertFails() async throws {
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg], failingAudit: true) { app, _ in
            for path in ["acme/secret", "acme/secret/1.0.0", "acme/secret/1.0.0.json",
                         "acme/secret/1.0.0.zip", "acme/secret/1.0.0/Package.swift"] {
                let headers = path.hasSuffix("Package.swift") ? swiftBearerHeaders("other-tok") : bearerHeaders("other-tok")
                try await app.test(.GET, path, headers: headers) { res async in
                    XCTAssertEqual(res.status, .internalServerError, path)
                    XCTAssertFalse(res.body.string.contains("other-tok"))
                }
            }
        }
    }

    func testDeniedReadFailsClosedWithoutRequiredAuditConfiguration() async throws {
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg], configureAudit: false) { app, _ in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .internalServerError)
                XCTAssertFalse(res.body.string.contains("other-tok"))
            }
        }
    }

    private func withReadDatabase(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Disposable PostgreSQL integration is not configured")
        }
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg], configureAudit: false) { app, _ in
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            do {
                try await Organization(id: Self.ownerOrg, name: "Owner", slug: Self.ownerSlug).create(on: app.db)
                try await User(id: Self.otherUser, email: "reader@example.com", name: "Reader").create(on: app.db)
                configureAuditLog(app, redactor: .init())
                try await body(app)
            } catch {
                try? await app.autoRevert()
                throw error
            }
            try await app.autoRevert()
        }
    }

    func testDeniedReadsPersistRequiredAuditFieldsInDatabase() async throws {
        try await withReadDatabase { app in
            let start = Date()
            for path in ["acme/secret", "acme/secret/1.0.0", "acme/secret/1.0.0.json",
                         "acme/secret/1.0.0.zip", "acme/secret/1.0.0/Package.swift"] {
                let headers = path.hasSuffix("Package.swift") ? swiftBearerHeaders("other-tok") : bearerHeaders("other-tok")
                try await app.test(.GET, path, headers: headers) { res async in
                    XCTAssertEqual(res.status, .notFound)
                }
            }
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 5)
            for event in events {
                XCTAssertEqual(event.action, "package.read.denied")
                XCTAssertEqual(event.outcome, .denied)
                XCTAssertEqual(event.$organization.id, Self.ownerOrg)
                XCTAssertEqual(event.organizationLabel, Self.ownerSlug)
                XCTAssertEqual(event.$actor.id, Self.otherUser)
                XCTAssertEqual(event.actorLabel, Self.tokenLabel)
                XCTAssertTrue(["acme.secret", "acme.secret@1.0.0"].contains(event.subject))
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(event.createdAt), start)
                XCTAssertLessThanOrEqual(try XCTUnwrap(event.createdAt), Date())
            }
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let rows = try await sql.raw("SELECT row_to_json(audit_events)::text AS payload FROM audit_events").all()
            for row in rows {
                XCTAssertFalse(try row.decode(column: "payload", as: String.self).contains("other-tok"))
            }
        }
    }

    func testDeniedReadDatabaseInsertFailureReturnsServerError() async throws {
        try await withReadDatabase { app in
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE audit_events ADD CONSTRAINT reject_read_fixture CHECK (action <> 'package.read.denied')").run()
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .internalServerError)
                XCTAssertFalse(res.body.string.contains("reject_read_fixture"))
                XCTAssertFalse(res.body.string.contains("other-tok"))
            }
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testOwnerProbeDatabaseFailureDoesNotCompleteDenialWithoutAudit() async throws {
        try await withReadDatabase { app in
            app.packageQueryFactory = { req in FluentPackageQuery(database: req.db) }
            let routes = RegistryRouting.group(app).grouped(ReadIdentityMiddleware())
            routes.get("audit-probe") { req async throws -> HTTPStatus in
                try await req.auditDeniedReadIfHidden(error: .packageNotFound, scope: "acme", name: "secret", version: nil)
                return .notFound
            }
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE scopes RENAME TO unavailable_read_scope_fixture").run()
            do {
                try await app.test(.GET, "audit-probe", headers: bearerHeaders("other-tok")) { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                    XCTAssertFalse(res.body.string.contains("unavailable_read_scope_fixture"))
                }
            } catch {
                try await sql.raw("ALTER TABLE unavailable_read_scope_fixture RENAME TO scopes").run()
                throw error
            }
            try await sql.raw("ALTER TABLE unavailable_read_scope_fixture RENAME TO scopes").run()
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    // MARK: - deny 감사(인증된 요청)

    func testAuthenticatedDeniedPrivateListReadIsAudited() async throws {
        // 다른 org 토큰이 존재하는 private를 조회 → 404(유지) + package.read.denied 감사.
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app, audit in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)   // 와이어 응답은 부재와 동일(anti-enumeration 유지)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertNotNil(rec, "인증된 private 거부는 감사된다")
            XCTAssertEqual(rec?.subject, "acme.secret")
            XCTAssertEqual(rec?.actorLabel, Self.tokenLabel, "토큰 이름 라벨이 actor로 기록")
            XCTAssertEqual(rec?.actorUserID, Self.otherUser)
            // F1(Codex #216): 소유 org에 귀속돼야 org 감사 피드(GET /api/orgs/:id/audit)에 노출된다.
            XCTAssertEqual(rec?.organizationID, Self.ownerOrg, "deny는 소유 org에 귀속")
            XCTAssertEqual(rec?.organizationLabel, Self.ownerSlug)
            let leaked = await audit.leaks("other-tok")
            XCTAssertFalse(leaked, "평문 토큰(bearer 시크릿)이 감사에 누출되지 않는다")
        }
    }

    func testAuthenticatedDeniedManifestReadIsAudited() async throws {
        // F2(Codex #216): SwiftPM resolve가 fetch하는 매니페스트 라우트의 거부도 감사(공유 헬퍼).
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app, audit in
            try await app.test(.GET, "acme/secret/1.0.0/Package.swift", headers: swiftBearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertEqual(rec?.subject, "acme.secret@1.0.0")
            XCTAssertEqual(rec?.organizationID, Self.ownerOrg)
        }
    }

    func testAuthenticatedDeniedJSONFormVersionReadIsAudited() async throws {
        // F3(Codex #216): `.json` 표현형(`1.0.0.json`)은 첫 조회가 invalidVersion→stripped 재시도가 은닉
        // private로 packageNotFound가 될 수 있어 retry 경로도 감사한다.
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app, audit in
            try await app.test(.GET, "acme/secret/1.0.0.json", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertNotNil(rec, ".json 표현형 거부도 감사")
            XCTAssertEqual(rec?.subject, "acme.secret@1.0.0")
        }
    }

    func testAuthenticatedDeniedPrivateVersionReadIsAudited() async throws {
        // 메타데이터 라우트도 동일 — subject에 버전 포함.
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app, audit in
            try await app.test(.GET, "acme/secret/1.0.0", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertEqual(rec?.subject, "acme.secret@1.0.0")
        }
    }

    actor SignedArchiveStore: ArtifactStore {
        private(set) var opens = 0
        private(set) var signs = 0
        private(set) var expectedBytes: Int64?
        private(set) var expiry: TimeInterval?
        private(set) var transferReference: UUID?
        let downloadURL: String
        let failure: ArtifactStoreError?
        init(downloadURL: String = "https://storage.example/fixture.zip?signature=fixture", failure: ArtifactStoreError? = nil) {
            self.downloadURL = downloadURL
            self.failure = failure
        }
        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
            opens += 1
            return ArtifactObject(stream: ArtifactByteStream(buffers: [ByteBuffer(bytes: [1, 2, 3])]), byteCount: 3)
        }
        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {}
        func signedDownloadURL(storageKey: String, expectedByteCount: Int64, expiresIn: TimeInterval, transferReference: UUID?) async throws -> URL {
            signs += 1
            expectedBytes = expectedByteCount
            expiry = expiresIn
            self.transferReference = transferReference
            if let failure { throw failure }
            return URL(string: downloadURL)!
        }
    }

    private struct StubTransferLedger: TransferLedger {
        var fails = false
        func record(storageKey: String, requester: String, at: Date) async throws {
            if fails { throw Abort(.internalServerError) }
        }
    }

    private actor CapturingTransferReferences: DownloadTransferReferenceStore {
        private(set) var references: [DownloadTransferReference] = []

        func bind(_ reference: DownloadTransferReference, storageKey: String) async throws {
            XCTAssertTrue(storageKey.hasSuffix("/source-archive.zip"))
            references.append(reference)
        }
    }

    func testAuthorizedArchiveBindsPublicResponseAndPrivateSignatureWithoutCountingHead() async throws {
        let store = SignedArchiveStore()
        let bindings = CapturingTransferReferences()
        let edgeID = UUID()
        try await withReadApp(environment: .production, tokenToOrg: ["member-tok": Self.ownerOrg]) { app, _ in
            app.artifactStoreFactory = { _ in store }
            app.transferLedgerFactory = { _ in StubTransferLedger() }
            app.downloadTransferReferenceFactory = { _ in bindings }
            let headers: HTTPHeaders = ["X-SwiftRegistry-Delivery-ID": edgeID.uuidString]
            try await app.test(.HEAD, "demo/public-pkg/1.0.0.zip", headers: headers) { res async in
                XCTAssertEqual(res.status, .ok)
            }
            try await app.test(.GET, "acme/secret/1.0.0.zip", headers: headers) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            try await app.test(.GET, "demo/public-pkg/1.0.0.zip", headers: headers) { res async in
                XCTAssertEqual(res.status, .ok)
            }
            var privateHeaders = bearerHeaders("member-tok")
            privateHeaders.add(name: "X-SwiftRegistry-Delivery-ID", value: edgeID.uuidString)
            try await app.test(.GET, "acme/secret/1.0.0.zip", headers: privateHeaders) { res async in
                XCTAssertEqual(res.status, .seeOther)
            }
        }
        let recorded = await bindings.references
        XCTAssertEqual(recorded.map { $0.source.rawValue }, ["registry", "signed"])
        XCTAssertEqual(recorded.map { $0.maximumBytes }, [3, 3])
        XCTAssertEqual(recorded.first?.id, edgeID)
        XCTAssertNotEqual(recorded.last?.id, edgeID)
        let signedReference = await store.transferReference
        XCTAssertEqual(recorded.last?.id, signedReference)
    }

    func testLedgerFailureNeverReturnsSignedURL() async throws {
        let store = SignedArchiveStore()
        try await withReadApp(environment: .production, tokenToOrg: ["member-tok": Self.ownerOrg]) { app, _ in
            app.artifactStoreFactory = { _ in store }
            app.transferLedgerFactory = { _ in StubTransferLedger(fails: true) }
            try await app.test(.GET, "acme/secret/1.0.0.zip", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .internalServerError)
                XCTAssertNil(res.headers.first(name: .location))
                XCTAssertFalse(res.body.string.contains("signature=fixture"))
            }
        }
        let signs = await store.signs
        XCTAssertEqual(signs, 1)
    }

    func testProductionPrivateArchiveUsesSignedURLWithoutStreaming() async throws {
        let store = SignedArchiveStore()
        try await withReadApp(environment: .production, tokenToOrg: ["member-tok": Self.ownerOrg]) { app, _ in
            app.artifactStoreFactory = { _ in store }
            try await app.test(.GET, "acme/secret/1.0.0.zip", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .seeOther)
                XCTAssertEqual(res.headers.first(name: .location), "https://storage.example/fixture.zip?signature=fixture")
                XCTAssertTrue(res.headers.first(name: .cacheControl)?.contains("no-store") ?? false)
                XCTAssertEqual(res.headers.first(name: "X-Swift-Package-Signature-Format"), "cms-1.0.0")
                XCTAssertEqual(res.headers.first(name: "X-Swift-Package-Signature"), "Zml4dHVyZQ==")
            }
        }
        let opens = await store.opens
        let signs = await store.signs
        XCTAssertEqual(opens, 0)
        XCTAssertEqual(signs, 1)
        let expectedBytes = await store.expectedBytes
        let expiry = await store.expiry
        XCTAssertEqual(expectedBytes, 3)
        XCTAssertEqual(expiry, 60)
    }

    func testProductionPrivateArchiveValidatesRangeBeforeSigning() async throws {
        let store = SignedArchiveStore()
        try await withReadApp(environment: .production, tokenToOrg: ["member-tok": Self.ownerOrg]) { app, _ in
            app.artifactStoreFactory = { _ in store }
            for (range, status) in [("bytes=0-1", HTTPResponseStatus.seeOther), ("bytes=3-", .rangeNotSatisfiable)] {
                var headers = bearerHeaders("member-tok")
                headers.replaceOrAdd(name: .range, value: range)
                try await app.test(.GET, "acme/secret/1.0.0.zip", headers: headers) { res async in
                    XCTAssertEqual(res.status, status)
                    if status == .rangeNotSatisfiable { XCTAssertNil(res.headers.first(name: .location)) }
                }
            }
        }
        let signs = await store.signs
        let opens = await store.opens
        XCTAssertEqual(signs, 1)
        XCTAssertEqual(opens, 0)
    }

    func testYankedProductionPrivateArchiveNeverSigns() async throws {
        let store = SignedArchiveStore()
        let query = InMemoryPackageQuery(packages: [
            .init(scope: "acme", name: "secret", canonicalURL: "github.com/acme/secret", releases: [
                .init(version: "1.0.0", isYanked: true, createdAt: Date(),
                      sourceArchive: ArtifactDigest(sha256Hex: String(repeating: "a", count: 64), byteSize: 3),
                      sourceArchiveStorageKey: "fixture.zip", manifests: []),
            ], visibility: .private, ownerOrganizationID: Self.ownerOrg,
               authorizedPrincipals: [.token(tokenID: Self.ownerToken, organizationID: Self.ownerOrg)]),
        ])
        try await withReadApp(environment: .production, tokenToOrg: ["member-tok": Self.ownerOrg]) { app, _ in
            app.packageQueryFactory = { _ in query }
            app.artifactStoreFactory = { _ in store }
            try await app.test(.GET, "acme/secret/1.0.0.zip", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .gone)
                XCTAssertNil(res.headers.first(name: .location))
            }
        }
        let signs = await store.signs
        let opens = await store.opens
        XCTAssertEqual(signs, 0)
        XCTAssertEqual(opens, 0)
    }

    func testProductionSignedURLFailureDoesNotFallBackToStreaming() async throws {
        let cases: [(String, ArtifactStoreError?, HTTPResponseStatus)] = [
            ("http://storage.example/fixture.zip", nil, .internalServerError),
            ("https://user:password@storage.example/fixture.zip", nil, .internalServerError),
            ("https://storage.example/fixture.zip#fragment", nil, .internalServerError),
            ("https://storage.example/fixture.zip", .storageUnavailable, .internalServerError),
            ("https://storage.example/fixture.zip", .objectNotFound, .notFound),
        ]
        for (url, failure, expected) in cases {
            let store = SignedArchiveStore(downloadURL: url, failure: failure)
            try await withReadApp(environment: .production, tokenToOrg: ["member-tok": Self.ownerOrg]) { app, _ in
                app.artifactStoreFactory = { _ in store }
                try await app.test(.GET, "acme/secret/1.0.0.zip", headers: bearerHeaders("member-tok")) { res async in
                    XCTAssertEqual(res.status, expected)
                    XCTAssertNil(res.headers.first(name: .location))
                }
            }
            let opens = await store.opens
            XCTAssertEqual(opens, 0)
        }
    }

    func testPublicProductionAndPrivateDevelopmentKeepStreaming() async throws {
        for (environment, path, token) in [(Environment.production, "demo/public-pkg/1.0.0.zip", ""), (.testing, "acme/secret/1.0.0.zip", "member-tok")] {
            let store = SignedArchiveStore()
            try await withReadApp(environment: environment, tokenToOrg: ["member-tok": Self.ownerOrg]) { app, _ in
                app.artifactStoreFactory = { _ in store }
                let headers: HTTPHeaders = token.isEmpty ? [:] : bearerHeaders(token)
                try await app.test(.GET, path, headers: headers) { res async in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(Array(res.body.readableBytesView), [1, 2, 3])
                    XCTAssertNil(res.headers.first(name: .location))
                }
            }
            let opens = await store.opens
            let signs = await store.signs
            XCTAssertEqual(opens, 1)
            XCTAssertEqual(signs, 0)
        }
    }

    func testUnauthorizedProductionArchiveNeverSigns() async throws {
        for token in ["", "invalid", "other-tok"] {
            let store = SignedArchiveStore()
            try await withReadApp(environment: .production, tokenToOrg: ["other-tok": Self.otherOrg]) { app, _ in
                app.artifactStoreFactory = { _ in store }
                let headers: HTTPHeaders = token.isEmpty ? [:] : bearerHeaders(token)
                try await app.test(.GET, "acme/secret/1.0.0.zip", headers: headers) { res async in
                    XCTAssertEqual(res.status, .notFound)
                    XCTAssertNil(res.headers.first(name: .location))
                }
            }
            let opens = await store.opens
            let signs = await store.signs
            XCTAssertEqual(opens, 0)
            XCTAssertEqual(signs, 0)
        }
    }

    func testPrivateArchiveAuthorizationAndDenialAudit() async throws {
        for token in ["", "bogus", "other-tok", "member-tok"] {
            try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg, "member-tok": Self.ownerOrg]) { app, audit in
                let headers: HTTPHeaders = token.isEmpty ? [:] : ["Authorization": "Bearer \(token)"]
                try await app.test(.GET, "acme/secret/1.0.0.zip", headers: headers) { res async in
                    XCTAssertEqual(res.status, token == "member-tok" ? .ok : .notFound)
                    if token == "member-tok" {
                        XCTAssertEqual(Array(res.body.readableBytesView), [1, 2, 3])
                    }
                }
                let records = await audit.all()
                XCTAssertEqual(records.count, token == "other-tok" ? 1 : 0)
                if token == "other-tok" {
                    let record = try XCTUnwrap(records.first)
                    XCTAssertEqual(record.action, "package.read.denied")
                    XCTAssertEqual(record.outcome, .denied)
                    XCTAssertEqual(record.subject, "acme.secret@1.0.0")
                    XCTAssertEqual(record.organizationID, Self.ownerOrg)
                    XCTAssertEqual(record.organizationLabel, Self.ownerSlug)
                    XCTAssertEqual(record.actorUserID, Self.otherUser)
                    XCTAssertEqual(record.actorLabel, Self.tokenLabel)
                    let leaked = await audit.leaks(token)
                    XCTAssertFalse(leaked)
                }
            }
        }
    }

    // MARK: - 감사하지 않는 경우

    func testAnonymousDeniedPrivateReadIsNotAudited() async throws {
        // 익명(토큰 없음)의 private 404는 감사하지 않는다(프로브 노이즈 배제).
        try await withReadApp { app, audit in
            try await app.test(.GET, "acme/secret", headers: acceptHeaders) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertNil(rec, "익명 요청은 deny 감사 안 함")
        }
    }

    func testInvalidTokenDeniedReadIsNotAudited() async throws {
        // 무효 토큰은 익명으로 강등 → deny 감사 안 함(actor 없음).
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app, audit in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("bogus")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertNil(rec, "무효 토큰(익명)은 deny 감사 안 함")
        }
    }

    func testTrulyAbsentPackageIsNotAudited() async throws {
        // 인증됐어도 **실제 부재**(어떤 인가로도 없음)는 deny가 아니다 — allow-all 프로브도 실패.
        try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app, audit in
            try await app.test(.GET, "demo/ghost", headers: bearerHeaders("other-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertNil(rec, "실제 부재는 deny 감사 안 함(허위 deny 방지)")
        }
    }

    func testAuthorizedPrivateReadIsNotDeniedAudited() async throws {
        // 소유 org 토큰의 정상 200 read는 deny 감사가 없다.
        try await withReadApp(tokenToOrg: ["member-tok": Self.ownerOrg]) { app, audit in
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("member-tok")) { res async in
                XCTAssertEqual(res.status, .ok)
            }
            let rec = await audit.first(action: "package.read.denied")
            XCTAssertNil(rec, "인가된 성공 read는 deny 감사 없음")
        }
    }
    func testAuthenticatedDeniedReadRejectsMissingActorAttribution() async throws {
        for label: String? in [nil, "", " \t\n"] {
            try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg], actorLabel: label) { app, audit in
                for path in ["acme/secret", "acme/secret/1.0.0", "acme/secret/1.0.0.json", "acme/secret/1.0.0.zip", "acme/secret/1.0.0/Package.swift"] {
                    let headers = path.hasSuffix("Package.swift") ? swiftBearerHeaders("other-tok") : bearerHeaders("other-tok")
                    try await app.test(.GET, path, headers: headers) { res async in
                        XCTAssertEqual(res.status, .internalServerError)
                        XCTAssertFalse(res.body.string.contains("other-tok"))
                    }
                }
                let records = await audit.all()
                XCTAssertTrue(records.isEmpty)
            }
        }
    }

    func testAuthenticatedDeniedReadRejectsMissingTenantAttribution() async throws {
        for slug in ["", " \t\n"] {
            try await withReadApp(tokenToOrg: ["other-tok": Self.otherOrg]) { app, audit in
                app.packageQueryFactory = { _ in
                    InMemoryPackageQuery(packages: [.init(scope: "acme", name: "secret", canonicalURL: "github.com/acme/secret",
                        releases: [], visibility: .private, ownerOrganizationID: Self.ownerOrg, ownerOrganizationSlug: slug)])
                }
                try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                }
                let records = await audit.all()
                XCTAssertTrue(records.isEmpty)
            }
        }
    }

    func testServicePrincipalLabelRetainsAuthenticatedDenial() async throws {
        try await withReadApp { app, audit in
            app.publishAuthenticatorFactory = { _ in
                StubReadAuthenticator(tokenToOrg: ["service-tok": Self.otherOrg], actorLabel: "service-ci", userID: nil)
            }
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("service-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let records = await audit.all()
            XCTAssertEqual(records.count, 1)
            XCTAssertNil(records.first?.actorUserID)
            XCTAssertEqual(records.first?.actorLabel, "service-ci")
            XCTAssertEqual(records.first?.organizationID, Self.ownerOrg)
        }
    }

    func testMissingAttributionDoesNotPersistUnattributedDatabaseRows() async throws {
        try await withReadDatabase { app in
            for label: String? in [nil, "", " \t\n"] {
                app.publishAuthenticatorFactory = { _ in
                    StubReadAuthenticator(tokenToOrg: ["other-tok": Self.otherOrg], actorLabel: label)
                }
                try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                }
            }
            app.publishAuthenticatorFactory = { _ in StubReadAuthenticator(tokenToOrg: ["other-tok": Self.otherOrg]) }
            for slug in ["", " \t\n"] {
                app.packageQueryFactory = { _ in
                    InMemoryPackageQuery(packages: [.init(scope: "acme", name: "secret", canonicalURL: "github.com/acme/secret",
                        releases: [], visibility: .private, ownerOrganizationID: Self.ownerOrg, ownerOrganizationSlug: slug)])
                }
                try await app.test(.GET, "acme/secret", headers: bearerHeaders("other-tok")) { res async in
                    XCTAssertEqual(res.status, .internalServerError)
                }
            }
            let missingCount = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(missingCount, 0)
            app.packageQueryFactory = { _ in Self.query }
            app.publishAuthenticatorFactory = { _ in
                StubReadAuthenticator(tokenToOrg: ["service-tok": Self.otherOrg], actorLabel: "service-ci", userID: nil)
            }
            try await app.test(.GET, "acme/secret", headers: bearerHeaders("service-tok")) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events.first?.$organization.id, Self.ownerOrg)
            XCTAssertEqual(events.first?.organizationLabel, Self.ownerSlug)
            XCTAssertNil(events.first?.$actor.id)
            XCTAssertEqual(events.first?.actorLabel, "service-ci")
            XCTAssertEqual(events.first?.outcome, .denied)
        }
    }

}
