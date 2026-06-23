import XCTVapor
import Fluent
import FluentPostgresDriver
import NIOCore
@testable import RegistryAPI
@testable import RegistryCore

/// **End-to-end** 발행→조회 라운드트립(#41). 실 Postgres + 인메모리 객체 스토리지로 publish 전 경로
/// (멀티파트→검증→추출→체크섬→put→트랜잭션 영속→201)와, 그 뒤 읽기 경로(메타데이터/다운로드/매니페스트)를
/// 한 앱에서 통합 검증한다. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1` + `DATABASE_URL`이 없으면 XCTSkip.
final class PublishE2ETests: XCTestCase {
    // FIX3 fixture: MyPkg/Package.swift(5.9, deflate) + Package@swift-5.10.swift + 소스. 발행 회귀 픽스처.
    private static let archiveBase64 = "UEsDBBQAAAAIAAAAIQAGl3B/UAAAAFoAAAATAAAATXlQa2cvUGFja2FnZS5zd2lmdNPXVyguz0wr0S3Jz88p1i1LLSrOzM+zMtWz5MrMLcgvKlEISEzOTkxPdUktTi7KLCgBynLlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAATXlQa2cvUGFja2FnZUBzd2lmdC01LjEwLnN3aWZ009dXKC7PTCvRLcnPzynWLUstKs7Mz7My1TM04MrMLcgvKlEISEzOTkxPdUktTi7KLCgBSnPlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQA9qTadGQAAABcAAAAfAAAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdCsoTcrJTFbISS1RSMwrLk8tUrBVMDHiAgBQSwECFAMUAAAACAAAACEABpdwf1AAAABaAAAAEwAAAAAAAAAAAAAApIEAAAAATXlQa2cvUGFja2FnZS5zd2lmdFBLAQIUAxQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAAAAAAAAAAAACkgYEAAABNeVBrZy9QYWNrYWdlQHN3aWZ0LTUuMTAuc3dpZnRQSwECFAMUAAAACAAAACEAPak2nRkAAAAXAAAAHwAAAAAAAAAAAAAApIEOAQAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdFBLBQYAAAAAAwADANoAAABkAQAAAAA="
    private static var archiveBytes: [UInt8] { Array(Data(base64Encoded: archiveBase64)!) }
    private static let boundary = "e2eboundary"

    private struct StubAuth: PublishAuthenticator {
        let identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity { identity }
    }

    func testPublishThenRetrieveRoundTrip() async throws {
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
            // packageQuery는 기본 팩토리(req.db 바인딩 FluentPackageQuery)를 사용한다.

            RegistryRouting.installProblemRenderer(app)
            let registry = RegistryRouting.group(app)
            try registry.register(collection: PackageController())
            try registry.register(collection: ManifestController())
            try registry.register(collection: PublishController())

            try? await app.autoRevert()
            try await app.autoMigrate()

            // 발행 대상 조직을 시드하고, 그 조직에 귀속된 신원을 인증기로 주입한다.
            let organization = try Organization(name: "Acme", slug: "acme-org")
            try await organization.create(on: app.db)
            let orgID = try organization.requireID()
            app.publishAuthenticatorFactory = { _ in
                StubAuth(identity: PublishIdentity(organizationID: orgID, actorLabel: "ci",
                                                   organizationLabel: "acme-org", scopes: [.read, .write]))
            }

            try await runRoundTrip(app)
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
        try? await app.autoRevert()
        try await app.asyncShutdown()
    }

    private func runRoundTrip(_ app: Application) async throws {
        // 1. PUBLISH — PUT /acme/tool/1.0.0 (multipart source-archive) → 201 + Location.
        try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
            req.headers.bearerAuthorization = .init(token: "e2e")
            req.headers.contentType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": Self.boundary])
            var body = ByteBuffer()
            body.writeString("--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"source-archive\"; filename=\"a.zip\"\r\nContent-Type: application/zip\r\n\r\n")
            body.writeBytes(Self.archiveBytes)
            body.writeString("\r\n--\(Self.boundary)--\r\n")
            req.body = body
        }) { res async in
            XCTAssertEqual(res.status, .created)
            XCTAssertEqual(res.headers.first(name: .location), "https://registry.test/acme/tool/1.0.0")
        }

        let jsonAccept: HTTPHeaders = ["Accept": "application/vnd.swift.registry.v1+json"]

        // 2. METADATA — GET /acme/tool/1.0.0 → 200, 본문에 version.
        try await app.test(.GET, "acme/tool/1.0.0", headers: jsonAccept) { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertTrue(res.body.string.contains("\"1.0.0\""), "metadata should report the published version")
        }

        // 3. DOWNLOAD — GET /acme/tool/1.0.0.zip → 200, 발행한 바이트와 동일(객체 스토리지 라운드트립).
        try await app.test(.GET, "acme/tool/1.0.0.zip") { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.headers.first(name: .contentType), "application/zip")
            XCTAssertEqual(Array(res.body.readableBytesView), Self.archiveBytes)
        }

        // 4. MANIFEST — GET /acme/tool/1.0.0/Package.swift → 200, text/x-swift, 기본 매니페스트 본문.
        try await app.test(.GET, "acme/tool/1.0.0/Package.swift", headers: ["Accept": "application/vnd.swift.registry.v1+swift"]) { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.headers.first(name: .contentType), "text/x-swift")
            XCTAssertTrue(res.body.string.contains("swift-tools-version:5.9"))
        }
    }
}
