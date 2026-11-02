import XCTVapor
import Fluent
import FluentPostgresDriver
import NIOCore
@testable import RegistryAPI
@testable import RegistryCore

/// **End-to-end** 발행→조회 라운드트립(#41). 실 Postgres + 인메모리 객체 스토리지로 publish 전 경로
/// (멀티파트→검증→추출→체크섬→put→트랜잭션 영속→201)와, 그 뒤 읽기 경로(메타데이터/다운로드/매니페스트)를
/// 한 앱에서 통합 검증한다. 읽기 라우트는 프로덕션과 동일하게 ReadIdentityMiddleware/ReadCachePolicyMiddleware로
/// 감싸 #50 private read 인가까지 통합 검증한다. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1` +
/// `DATABASE_URL`이 없으면 XCTSkip.
final class PublishE2ETests: XCTestCase {
    // FIX3 fixture: MyPkg/Package.swift(5.9, deflate) + Package@swift-5.10.swift + 소스. 발행 회귀 픽스처.
    private static let archiveBase64 = "UEsDBBQAAAAIAAAAIQAGl3B/UAAAAFoAAAATAAAATXlQa2cvUGFja2FnZS5zd2lmdNPXVyguz0wr0S3Jz88p1i1LLSrOzM+zMtWz5MrMLcgvKlEISEzOTkxPdUktTi7KLCgBynLlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAATXlQa2cvUGFja2FnZUBzd2lmdC01LjEwLnN3aWZ009dXKC7PTCvRLcnPzynWLUstKs7Mz7My1TM04MrMLcgvKlEISEzOTkxPdUktTi7KLCgBSnPlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQA9qTadGQAAABcAAAAfAAAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdCsoTcrJTFbISS1RSMwrLk8tUrBVMDHiAgBQSwECFAMUAAAACAAAACEABpdwf1AAAABaAAAAEwAAAAAAAAAAAAAApIEAAAAATXlQa2cvUGFja2FnZS5zd2lmdFBLAQIUAxQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAAAAAAAAAAAACkgYEAAABNeVBrZy9QYWNrYWdlQHN3aWZ0LTUuMTAuc3dpZnRQSwECFAMUAAAACAAAACEAPak2nRkAAAAXAAAAHwAAAAAAAAAAAAAApIEOAQAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdFBLBQYAAAAAAwADANoAAABkAQAAAAA="
    private static var archiveBytes: [UInt8] { Array(Data(base64Encoded: archiveBase64)!) }
    private static let boundary = "e2eboundary"
    private static let jsonAccept: HTTPHeaders = ["Accept": "application/vnd.swift.registry.v1+json"]

    private struct StubAuth: PublishAuthenticator {
        let identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity { identity }
    }

    /// DB 통합 앱을 만들고(스킵 가드 + 마이그레이션 + 발행 조직/신원 시드), 읽기 라우트를 프로덕션과 동일한
    /// 미들웨어 그룹으로 등록한 뒤 `body(app, orgID)`를 실행한다. orgID는 발행 신원·소유 org이며, 인증된 read는
    /// Bearer `e2e`(이 org의 [.read,.write] = packageRead 부여)로 수행한다.
    private func withE2EApp(_ body: (Application, UUID) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — E2E 통합 테스트 건너뜀.")
        }
        guard let dbURL = ProcessInfo.processInfo.environment["DATABASE_URL"], !dbURL.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — E2E 통합 테스트 건너뜀(CI엔 DB 없음).")
        }

        let app = try await Application.make(.testing)
        let artifactStore = InMemoryArtifactStore()
        do {
            // 인프라(Configure 핵심): DB + 불변식 미들웨어 + 마이그레이션.
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL)), as: .psql)
            app.databases.middleware.use(ReleaseMiddleware(), on: .psql)
            app.databases.middleware.use(ImmutableModelMiddleware<Artifact>(allowDelete: false), on: .psql)
            app.databases.middleware.use(ManifestDocumentMiddleware(), on: .psql)
            app.databases.middleware.use(ImmutableModelMiddleware<ManifestDocument>(allowDelete: false), on: .psql)
            app.databases.middleware.use(ImmutableModelMiddleware<AuditEvent>(allowDelete: false), on: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            app.registryBaseURL = "https://registry.test"

            // 발행 put과 다운로드 get이 공유하는 인메모리 객체 스토리지(S3 없이).
            app.artifactStoreFactory = { _ in artifactStore }
            app.publishStoreFactory = { request in FluentPublishStore(database: request.db) }
            configureTransferLedger(app)
            // packageQuery는 기본 팩토리(req.db 바인딩 FluentPackageQuery)를 사용한다.

            RegistryRouting.installProblemRenderer(app)
            let registry = RegistryRouting.group(app)
            // 프로덕션 Routes.swift와 동일: 읽기 라우트는 ReadIdentity/ReadCachePolicy 미들웨어로 감싼다.
            let readRoutes = registry.grouped(ReadCachePolicyMiddleware(), ReadIdentityMiddleware())
            try readRoutes.register(collection: PackageController())
            try readRoutes.register(collection: ManifestController())
            try registry.register(collection: PublishController())

            try? await app.autoRevert()
            try await app.autoMigrate()

            // 발행 대상 조직을 시드하고, 그 조직에 귀속된 신원을 인증기로 주입한다(publish·인증된 read 공용).
            let organization = try Organization(name: "Acme", slug: "acme-org")
            try await organization.create(on: app.db)
            try await OrganizationSubscription(organizationID: organization.requireID(), tier: .pro, customerKey: UUID().uuidString,
                currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(2_592_000)).create(on: app.db)
            let orgID = try organization.requireID()
            app.publishAuthenticatorFactory = { _ in
                StubAuth(identity: PublishIdentity(organizationID: orgID, actorLabel: "ci",
                                                   organizationLabel: "acme-org", scopes: [.read, .write]))
            }

            try await body(app, orgID)
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
        try? await app.autoRevert()
        try await app.asyncShutdown()
    }

    /// PUT /acme/tool/1.0.0 발행. `visibility`가 있으면 `X-Swift-Registry-Visibility` 헤더로 보낸다(없으면 기본 private).
    private func publish(_ app: Application, visibility: String?) async throws {
        try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
            req.headers.bearerAuthorization = .init(token: "e2e")
            req.headers.contentType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": Self.boundary])
            if let visibility { req.headers.replaceOrAdd(name: "X-Swift-Registry-Visibility", value: visibility) }
            var body = ByteBuffer()
            body.writeString("--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"source-archive\"; filename=\"a.zip\"\r\nContent-Type: application/zip\r\n\r\n")
            body.writeBytes(Self.archiveBytes)
            body.writeString("\r\n--\(Self.boundary)--\r\n")
            req.body = body
        }) { res async in
            XCTAssertEqual(res.status, .created)
            XCTAssertEqual(res.headers.first(name: .location), "https://registry.test/acme/tool/1.0.0")
        }
    }

    func testPublishThenRetrieveRoundTrip() async throws {
        try await withE2EApp { app, _ in
            // public으로 발행 → 익명 read 라운드트립(메타데이터/다운로드/매니페스트).
            try await self.publish(app, visibility: "public")
            try await self.runAnonymousReadRoundTrip(app)
        }
    }

    func testPublishPrivateEnforcesReadAuthorization() async throws {
        try await withE2EApp { app, _ in
            // 기본(헤더 없음) → private 발행. 익명 read는 부재와 동일한 404, 소유 org 토큰은 200.
            try await self.publish(app, visibility: nil)

            // 익명: 메타데이터·다운로드·매니페스트·목록 모두 404(존재 누출 금지).
            try await app.test(.GET, "acme/tool/1.0.0", headers: Self.jsonAccept) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            try await app.test(.GET, "acme/tool", headers: Self.jsonAccept) { res async in
                XCTAssertEqual(res.status, .notFound)
            }
            try await app.test(.GET, "acme/tool/1.0.0.zip") { res async in
                XCTAssertEqual(res.status, .notFound)
            }

            // 소유 org Bearer 토큰: private를 읽을 수 있고(200), 공유 캐시 금지 헤더가 붙는다.
            let auth: HTTPHeaders = ["Accept": "application/vnd.swift.registry.v1+json", "Authorization": "Bearer e2e"]
            try await app.test(.GET, "acme/tool/1.0.0", headers: auth) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"1.0.0\""))
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
        }
    }

    /// 익명 read 라운드트립(메타데이터/다운로드/매니페스트) — public 패키지 전제.
    private func runAnonymousReadRoundTrip(_ app: Application) async throws {
        // METADATA — GET /acme/tool/1.0.0 → 200, 본문에 version.
        try await app.test(.GET, "acme/tool/1.0.0", headers: Self.jsonAccept) { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertTrue(res.body.string.contains("\"1.0.0\""), "metadata should report the published version")
        }

        // DOWNLOAD — GET /acme/tool/1.0.0.zip → 200, 발행한 바이트와 동일(객체 스토리지 라운드트립).
        try await app.test(.GET, "acme/tool/1.0.0.zip") { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.headers.first(name: .contentType), "application/zip")
            XCTAssertEqual(Array(res.body.readableBytesView), Self.archiveBytes)
        }

        // MANIFEST — GET /acme/tool/1.0.0/Package.swift → 200, text/x-swift, 기본 매니페스트 본문.
        try await app.test(.GET, "acme/tool/1.0.0/Package.swift", headers: ["Accept": "application/vnd.swift.registry.v1+swift"]) { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.headers.first(name: .contentType), "text/x-swift")
            XCTAssertTrue(res.body.string.contains("swift-tools-version:5.9"))
        }
    }
}
