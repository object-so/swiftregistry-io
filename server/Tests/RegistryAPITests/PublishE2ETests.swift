import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
import NIOCore
import RegistryTestSupport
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
            app.registryCAProvider = { throw RegistryCA.Failure.unavailable }

            // 발행 put과 다운로드 get이 공유하는 인메모리 객체 스토리지(S3 없이).
            app.artifactStoreFactory = { _ in artifactStore }
            app.publishStoreFactory = { request in FluentPublishStore(database: request.db) }
            configureTransferLedger(app)
            // 발행 4xx는 필수 감사 저장을 거친다. 운영과 같은 DB 기록기를 연결한다.
            configureAuditLog(app, redactor: .init())
            // packageQuery는 기본 팩토리(req.db 바인딩 FluentPackageQuery)를 사용한다.

            RegistryRouting.installProblemRenderer(app)
            let registry = RegistryRouting.group(app)
            // 프로덕션 Routes.swift와 동일: 읽기 라우트는 ReadIdentity/ReadCachePolicy 미들웨어로 감싼다.
            let readRoutes = registry.grouped(ReadCachePolicyMiddleware(), ReadIdentityMiddleware())
            try readRoutes.register(collection: PackageController())
            try readRoutes.register(collection: ManifestController())
            try registry.register(collection: PublishController(signingValidation: .init(now: { PackageSignatureTestCertificates.time })))

            try? await app.autoRevert()
            try await app.autoMigrate()

            // 발행 대상 조직을 시드하고, 그 조직에 귀속된 신원을 인증기로 주입한다(publish·인증된 read 공용).
            let organization = try Organization(name: "Acme", slug: "acme-org")
            try await organization.create(on: app.db)
            try await OrganizationSubscription(organizationID: organization.requireID(), tier: .pro, customerKey: UUID().uuidString,
                currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(2_592_000)).create(on: app.db)
            let orgID = try organization.requireID()
            let token = try Token(organizationID: orgID, name: "ci", tokenHash: String(repeating: "e", count: 64), scopes: [.read, .write])
            try await token.create(on: app.db)
            let tokenID = try token.requireID()
            let scope = PackageScope(organizationID: orgID, scope: try Scope("acme"))
            try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("tool"))
            try await package.create(on: app.db)
            try await TokenPackageAccess(organizationID: orgID, scopeID: scope.requireID(), packageID: package.requireID(),
                                         tokenID: tokenID, permission: .publish).create(on: app.db)
            app.publishAuthenticatorFactory = { _ in
                StubAuth(identity: PublishIdentity(tokenID: tokenID, organizationID: orgID, actorLabel: "ci",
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
    private func publish(_ app: Application, visibility: String?, metadata: String? = nil) async throws {
        // Visibility belongs to explicit package creation, not a later release upload.
        let row = try await RegistryCore.Package.query(on: app.db).first()
        let package = try XCTUnwrap(row)
        package.visibility = visibility == "public" ? .public : .private
        try await package.update(on: app.db)
        try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
            req.headers.bearerAuthorization = .init(token: "e2e")
            req.headers.contentType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": Self.boundary])
            if let visibility { req.headers.replaceOrAdd(name: "X-Swift-Registry-Visibility", value: visibility) }
            var body = ByteBuffer()
            body.writeString("--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"source-archive\"; filename=\"a.zip\"\r\nContent-Type: application/zip\r\n\r\n")
            body.writeBytes(Self.archiveBytes)
            if let metadata {
                body.writeString("\r\n--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json\r\n\r\n")
                body.writeString(metadata)
            }
            body.writeString("\r\n--\(Self.boundary)--\r\n")
            req.body = body
        }) { res async in
            XCTAssertEqual(res.status, .created)
            XCTAssertEqual(res.headers.first(name: .location), "https://registry.test/acme/tool/1.0.0")
        }
    }

    func testMetadataPersistsAndReturnsOriginalObjectIncludingAdditionalFields() async throws {
        try await withE2EApp { app, _ in
            let raw = #"{ "z":1.2300,"author":{"name":"Mona","email":"mona@example.com","organization":{"name":"Org","url":"https://example.com"}},"description":"설명","licenseURL":"https://example.com/license","originalPublicationTime":"2024-02-29T12:30:00.123Z","readmeURL":"https://example.com/readme","repositoryURLs":["https://example.com/repo"],"extra":{"enabled":true,"values":[null,42,"x"]} }"#
            try await self.publish(app, visibility: "public", metadata: raw)
            let storedRelease = try await Release.query(on: app.db).first()
            let release = try XCTUnwrap(storedRelease)
            XCTAssertEqual(release.metadataRaw, raw)
            try await app.test(.GET, "acme/tool/1.0.0", headers: Self.jsonAccept) { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"metadata\":" + raw), res.body.string)
                let json = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as! [String: Any]
                let actual = try XCTUnwrap(json["metadata"] as? NSDictionary)
                let expected = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as! NSDictionary
                XCTAssertEqual(actual, expected)
            }
            guard let sql = app.db as? any SQLDatabase else { return XCTFail("PostgreSQL required") }
            struct Row: Decodable { let matches: Bool }
            let row = try await sql.raw("SELECT metadata = CAST(\(bind: raw) AS jsonb) AS matches FROM releases").first(decoding: Row.self)
            XCTAssertEqual(row?.matches, true)
        }
    }

    func testMetadataSchemaViolationsReturn422WithoutPersisting() async throws {
        try await assertMetadataRejected([
            #"{"readmeURL":"file:///etc/passwd"}"#,
            #"{"author":"Mona"}"#,
            #"{"originalPublicationTime":"yesterday"}"#,
            #"{"author":{"organization":{"name":"Org"}}}"#,
            "[]", "null", "{invalid"
        ], status: .unprocessableEntity)
    }

    func testOversizedMetadataReturns413WithoutPersisting() async throws {
        try await assertMetadataRejected(["{\"extra\":\"" + String(repeating: "x", count: ReleaseMetadata.maxBytes) + "\"}"], status: .payloadTooLarge)
    }

    private func assertMetadataRejected(_ values: [String], status: HTTPResponseStatus) async throws {
        try await withE2EApp { app, orgID in
            let packagesBefore = try await Package.query(on: app.db).count()
            for (index, raw) in values.enumerated() {
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                    req.headers.bearerAuthorization = .init(token: "e2e")
                    req.headers.contentType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": Self.boundary])
                    var body = ByteBuffer()
                    body.writeString("--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"source-archive\"\r\n\r\n")
                    body.writeBytes(Self.archiveBytes)
                    body.writeString("\r\n--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json\r\n\r\n\(raw)\r\n--\(Self.boundary)--\r\n")
                    req.body = body
                }) { res async throws in
                    XCTAssertEqual(res.status, status, res.body.string)
                    XCTAssertTrue(res.headers.contentType?.serialize().contains("problem+json") == true)
                    let problem = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as! [String: Any]
                    XCTAssertFalse((problem["detail"] as? String ?? "").isEmpty)
                }
                let releases = try await Release.query(on: app.db).count()
                let artifacts = try await Artifact.query(on: app.db).count()
                let packages = try await Package.query(on: app.db).count()
                XCTAssertEqual(releases, 0)
                XCTAssertEqual(artifacts, 0)
                XCTAssertEqual(packages, packagesBefore)
                let audits = try await AuditEvent.query(on: app.db)
                    .filter(\.$action == "package.publish.rejected").all()
                XCTAssertEqual(audits.count, index + 1)
                XCTAssertTrue(audits.allSatisfy {
                    $0.$organization.id == orgID && $0.organizationLabel == "acme-org"
                        && $0.actorLabel == "ci" && $0.subject == "acme/tool@1.0.0"
                        && $0.outcome == .failure && $0.detail == "http=\(status.code)"
                })
            }
        }
    }

    func testPublishWithoutMetadataReturnsEmptyObject() async throws {
        try await withE2EApp { app, _ in
            try await self.publish(app, visibility: "public")
            let storedRelease = try await Release.query(on: app.db).first()
            let release = try XCTUnwrap(storedRelease)
            XCTAssertNil(release.metadataRaw)
            try await app.test(.GET, "acme/tool/1.0.0", headers: Self.jsonAccept) { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as! [String: Any]
                XCTAssertEqual(json["metadata"] as? NSDictionary, NSDictionary())
            }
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
    // F5 reuses the DB, multipart fixture, authenticated routes and required audit recorder above.
    private func requestPublish(_ app: Application, version: String = "1.0.0", asynchronous: Bool = true,
                                bytes: [UInt8] = PublishE2ETests.archiveBytes, metadata: String? = nil,
                                expected: HTTPResponseStatus = .accepted, detail: String? = nil,
                                signingWith chain: PackageSignatureTestCertificates? = nil,
                                token: String = "e2e", inspectProblem: (RegistryProblem) -> Void = { _ in }) async throws {
        try await app.test(.PUT, "acme/tool/\(version)", beforeRequest: { req in
            req.headers.bearerAuthorization = .init(token: token)
            req.headers.contentType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": Self.boundary])
            if asynchronous { req.headers.replaceOrAdd(name: "Prefer", value: "respond-async, wait=300") }
            var body = ByteBuffer()
            body.writeString("--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"source-archive\"\r\n\r\n")
            body.writeBytes(bytes)
            if let metadata {
                body.writeString("\r\n--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"metadata\"\r\n\r\n\(metadata)")
            }
            if let chain {
                req.headers.replaceOrAdd(name: "X-Swift-Package-Signature-Format", value: "cms-1.0.0")
                body.writeString("\r\n--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"source-archive-signature\"\r\n\r\n")
                body.writeBytes(try chain.sign(bytes))
                if let metadata {
                    body.writeString("\r\n--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"metadata-signature\"\r\n\r\n")
                    body.writeBytes(try chain.sign(Array(metadata.utf8)))
                }
            }
            body.writeString("\r\n--\(Self.boundary)--\r\n")
            req.body = body
        }) { res async throws in
            XCTAssertEqual(res.status, expected, res.body.string)
            if res.status.code >= 400 {
                inspectProblem(try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView)))
            }
            if let detail {
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem.detail, detail)
            }
            if expected == .accepted {
                XCTAssertTrue(res.headers.first(name: .location)?.hasPrefix("https://registry.test/publish-jobs/") == true)
                XCTAssertEqual(res.headers.first(name: .retryAfter), "60")
            }
            if expected == .serviceUnavailable { XCTAssertEqual(res.headers.first(name: .retryAfter), "60") }
        }
    }
    private func queued(_ app: Application) async throws -> PublishJob {
        let job = try await PublishJob.query(on: app.db).sort(\.$createdAt, .descending).first()
        return try XCTUnwrap(job)
    }
    private func stagingStore(_ app: Application) throws -> any ArtifactStore {
        try XCTUnwrap(app.artifactStoreFactory?(Request(application: app, method: .GET, url: "/", on: app.eventLoopGroup.next())))
    }
    private func tick(_ app: Application, store: (any ArtifactStore)? = nil, allowTrustedPublishing: Bool = false) async throws {
        let worker = AsyncPublishJob(database: app.db, store: try store ?? stagingStore(app), limits: app.publishQueueLimits,
            signingValidation: .init(now: { PackageSignatureTestCertificates.time }), allowTrustedPublishing: allowTrustedPublishing,
            registryCAProvider: app.registryCAProvider)
        try await app.db.transaction { tx in try await worker.run(tx) }
        try await worker.afterRun()
    }
    private func status(_ app: Application, job: PublishJob, expected: HTTPResponseStatus,
                        method: HTTPMethod = .GET, detail: String? = nil) async throws {
        let id = try job.requireID()
        try await app.test(method, "publish-jobs/\(id)", headers: ["Authorization": "Bearer e2e"]) { res async throws in
            XCTAssertEqual(res.status, expected, res.body.string)
            if expected == .accepted { XCTAssertEqual(res.headers.first(name: .retryAfter), "60") }
            if expected == .movedPermanently { XCTAssertEqual(res.headers.first(name: .location), job.releaseURL) }
            if let detail {
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem.detail, detail)
            }
        }
    }
    private enum QueuedSigningChange { case revokeCertificate, removeRoot, replaceSignerPolicy }

    private func assertQueuedSigningChange(_ change: QueuedSigningChange) async throws {
        try await withE2EApp { app, org in
            let chain = try PackageSignatureTestCertificates(intermediate: true)
            let root = SigningTrustRootRecord(organizationID: org, root: chain.root)
            try await root.create(on: app.db)
            let certificate = try SigningCertificateRecord(organizationID: org, signer: chain.signer, pem: chain.pemBundle)
            try await certificate.create(on: app.db)
            if case .replaceSignerPolicy = change {
                try await self.requestPublish(app, version: "0.9.0", asynchronous: false, expected: .created)
            }
            let metadata = #"{ "description": "original signed bytes" }"#
            try await self.requestPublish(app, metadata: metadata, signingWith: chain)
            let job = try await self.queued(app)
            switch change {
            case .revokeCertificate:
                certificate.status = "revoked"
                try await certificate.update(on: app.db)
            case .removeRoot:
                try await root.delete(on: app.db)
            case .replaceSignerPolicy:
                let packageResult = try await Package.query(on: app.db).first()
                let package = try XCTUnwrap(packageResult)
                let other = try PackageSignatureTestCertificates()
                try await PackageSigningPolicyRecord(packageID: package.requireID(), policy: .init(
                    requireSignature: true, allowedSigners: [other.signer.fingerprint], enforcement: .reject)).create(on: app.db)
            }
            var synchronousProblem: RegistryProblem?
            let status: HTTPResponseStatus
            if case .replaceSignerPolicy = change { status = .forbidden } else { status = .unprocessableEntity }
            try await self.requestPublish(app, version: "2.0.0", asynchronous: false, metadata: metadata,
                expected: status, signingWith: chain, inspectProblem: { synchronousProblem = $0 })
            let expected = try XCTUnwrap(synchronousProblem)
            try await self.tick(app)
            try await self.assertFailedUnpublished(app, job: job, status: expected.status, detail: expected.detail)
        }
    }

    private func assertFailedUnpublished(_ app: Application, job: PublishJob, status: Int, detail: String? = nil) async throws {
        let currentResult = try await PublishJob.find(job.requireID(), on: app.db)
        let current = try XCTUnwrap(currentResult)
        XCTAssertEqual(current.state, "failed")
        let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(try XCTUnwrap(current.problemJSON).utf8))
        XCTAssertEqual(problem.status, status)
        if let detail { XCTAssertEqual(problem.detail, detail) }
        let releases = try await Release.query(on: app.db).filter(\.$version == job.version).count()
        XCTAssertEqual(releases, 0)
        XCTAssertNil(current.stagingKey)
    }

    func testAsyncRevokedCertificateMatchesSynchronousFailure() async throws {
        try await assertQueuedSigningChange(.revokeCertificate)
    }
    func testAsyncRemovedTrustRootMatchesSynchronousFailure() async throws {
        try await assertQueuedSigningChange(.removeRoot)
    }
    func testAsyncChangedSignerPolicyMatchesSynchronousFailure() async throws {
        try await assertQueuedSigningChange(.replaceSignerPolicy)
    }
    func testAsyncSignedArchiveAndMetadataStillPublish() async throws {
        try await withE2EApp { app, org in
            let chain = try PackageSignatureTestCertificates(intermediate: true)
            try await SigningTrustRootRecord(organizationID: org, root: chain.root).create(on: app.db)
            let metadata = #"{ "description": "preserve exact metadata bytes" }"#
            try await self.requestPublish(app, metadata: metadata, signingWith: chain)
            let job = try await self.queued(app)
            try await self.tick(app)
            try await self.status(app, job: job, expected: .movedPermanently)
            let signatures = try await ReleaseSignatureRecord.query(on: app.db).all()
            XCTAssertEqual(signatures.count, 1)
            let input = try JSONDecoder().decode(QueuedPublishInput.self, from: Data(job.inputJSON.utf8))
            XCTAssertEqual(signatures.first?.archiveSignature, input.archiveSignature)
            XCTAssertEqual(signatures.first?.metadataSignature, input.metadataSignature)
            let releaseResult = try await Release.query(on: app.db).first()
            let release = try XCTUnwrap(releaseResult)
            XCTAssertEqual(release.metadataRaw, metadata)
        }
    }
    func testAsyncRevokedTokenCancelsQueuedJobAndReaperCleansStaging() async throws {
        try await withE2EApp { app, org in
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            let tokenResult = try await Token.query(on: app.db).first()
            let token = try XCTUnwrap(tokenResult)
            let identity = PublishIdentity(tokenID: try token.requireID(), organizationID: org,
                actorLabel: "ci", organizationLabel: "acme-org", scopes: [.admin])
            try await FluentTokenStore(database: app.db, identity: identity).revoke(id: token.requireID(), organizationID: org)
            let canceledResult = try await PublishJob.find(job.requireID(), on: app.db)
            let canceled = try XCTUnwrap(canceledResult)
            XCTAssertEqual(canceled.state, "canceled")
            XCTAssertNotNil(canceled.stagingKey)
            // A revoked credential cannot inspect even its retained cancellation tombstone.
            try await self.status(app, job: job, expected: .notFound)
            let worker = AsyncPublishJob(database: app.db, store: try self.stagingStore(app),
                limits: .init(staleAfter: 0))
            try await worker.afterRun()
            let cleanedResult = try await PublishJob.find(job.requireID(), on: app.db)
            let cleaned = try XCTUnwrap(cleanedResult)
            XCTAssertNil(cleaned.stagingKey)
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
        }
    }
    private struct MutatingPublishStore: ArtifactStore {
        let base: any ArtifactStore
        let mutate: @Sendable () async throws -> Void
        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
            try await base.open(storageKey: storageKey, range: range)
        }
        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {
            try await base.put(storageKey: storageKey, bytes: bytes, contentType: contentType)
            try await mutate()
        }
        func deleteStaging(storageKey: String) async throws {
            try await base.deleteStaging(storageKey: storageKey)
        }
    }
    private enum QueuedTokenChange { case revoke, expire, remove, narrowScopes, removeMembership }
    private func assertQueuedTokenChange(_ change: QueuedTokenChange, status: Int, duringUpload: Bool = false) async throws {
        try await withE2EApp { app, org in
            let tokenResult = try await Token.query(on: app.db).first()
            let token = try XCTUnwrap(tokenResult)
            if case .removeMembership = change {
                let user = User(email: "publisher@example.com", name: "Publisher")
                try await user.create(on: app.db)
                let userID = try user.requireID()
                try await Membership(userID: userID, organizationID: org, role: .admin).create(on: app.db)
                token.$user.id = userID
                try await token.update(on: app.db)
                let identity = PublishIdentity(tokenID: try token.requireID(), userID: userID, organizationID: org,
                    actorLabel: "ci", organizationLabel: "acme-org", scopes: [.write])
                app.publishAuthenticatorFactory = { _ in StubAuth(identity: identity) }
            }
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            let mutate: @Sendable () async throws -> Void = {
                switch change {
                case .revoke: token.revokedAt = Date(); try await token.update(on: app.db)
                case .expire: token.expiresAt = Date().addingTimeInterval(-1); try await token.update(on: app.db)
                case .remove: try await token.delete(on: app.db)
                case .narrowScopes: token.scopes = [.read]; try await token.update(on: app.db)
                case .removeMembership: try await Membership.query(on: app.db).delete()
                }
            }
            if duringUpload {
                let store = MutatingPublishStore(base: try self.stagingStore(app), mutate: mutate)
                try await self.tick(app, store: store)
            } else {
                try await mutate()
                try await self.tick(app)
            }
            try await self.assertFailedUnpublished(app, job: job, status: status)
        }
    }
    func testAsyncProcessingRejectsRevokedToken() async throws {
        try await assertQueuedTokenChange(.revoke, status: 401)
    }
    func testAsyncProcessingRejectsExpiredToken() async throws {
        try await assertQueuedTokenChange(.expire, status: 401)
    }
    func testAsyncProcessingRejectsDeletedToken() async throws {
        try await assertQueuedTokenChange(.remove, status: 401)
    }
    func testAsyncProcessingRejectsNarrowedTokenScopes() async throws {
        try await assertQueuedTokenChange(.narrowScopes, status: 403)
    }
    func testAsyncProcessingRejectsRemovedMembership() async throws {
        try await assertQueuedTokenChange(.removeMembership, status: 403)
    }

    func testAsyncFinalTransactionRejectsTokenRevokedDuringUpload() async throws {
        try await assertQueuedTokenChange(.revoke, status: 401, duringUpload: true)
    }
    func testAsyncFinalTransactionRejectsMembershipRemovedDuringUpload() async throws {
        try await assertQueuedTokenChange(.removeMembership, status: 403, duringUpload: true)
    }
    func testAsyncRoleDemotionToMemberPreservesPublishPermission() async throws {
        try await withE2EApp { app, org in
            let user = User(email: "member@example.com", name: "Member")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            let membership = Membership(userID: userID, organizationID: org, role: .admin)
            try await membership.create(on: app.db)
            let packageRow = try await RegistryCore.Package.query(on: app.db).first()
            let package = try XCTUnwrap(packageRow)
            try await PackageGrant(organizationID: org, scopeID: package.$scope.id, packageID: package.requireID(),
                                   subject: .member(membership.requireID()), permission: .publish).create(on: app.db)
            let tokenResult = try await Token.query(on: app.db).first()
            let token = try XCTUnwrap(tokenResult)
            token.$user.id = userID
            try await token.update(on: app.db)
            let identity = PublishIdentity(tokenID: try token.requireID(), userID: userID, organizationID: org,
                actorLabel: "ci", organizationLabel: "acme-org", scopes: [.write])
            app.publishAuthenticatorFactory = { _ in StubAuth(identity: identity) }
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            membership.role = .member
            try await membership.update(on: app.db)
            XCTAssertTrue(Permission.roleGrants(.member, .packagePublish))
            try await self.tick(app)
            try await self.status(app, job: job, expected: .movedPermanently)
        }
    }
    func testAsyncChangedMetadataBytesFailSignatureReverification() async throws {
        try await withE2EApp { app, org in
            let chain = try PackageSignatureTestCertificates(intermediate: true)
            try await SigningTrustRootRecord(organizationID: org, root: chain.root).create(on: app.db)
            try await self.requestPublish(app, metadata: #"{"description":"original"}"#, signingWith: chain)
            let job = try await self.queued(app)
            var input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(job.inputJSON.utf8)) as? [String: Any])
            input["metadata"] = #"{"description":"changed"}"#
            job.inputJSON = String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self)
            try await job.update(on: app.db)
            try await self.tick(app)
            try await self.assertFailedUnpublished(app, job: job, status: 422)
        }
    }

    private func trustedPublishFixture(_ app: Application, org: UUID, version: String) async throws -> (token: String, registration: UUID) {
        let hasher = try TokenHasher(pepper: "trusted-publish-route-fixture")
        app.publishAuthenticatorFactory = { request in
            PublishTokenAuthenticator(db: request.db, hasher: hasher, envToken: nil, trustedPublishingEnabled: true)
        }
        let package = try await RegistryCore.Package.query(on: app.db).first()
        let packageID = try XCTUnwrap(package).requireID()
        let registration = UUID()
        let sql = try PublishJobs.sql(app.db)
        let row = try await sql.raw("""
            INSERT INTO trusted_publisher_registrations (id, organization_id, package_id, policy_json)
            VALUES (\(bind: registration), \(bind: org), \(bind: packageID), '{}')
            RETURNING epoch
            """).first()
        let epoch = try XCTUnwrap(row).decode(column: "epoch", as: UUID.self)
        let token = hasher.generateTrustedPublishCredential()
        try await sql.raw("""
            INSERT INTO trusted_publish_credentials
                (id, registration_id, organization_id, package_id, registration_epoch, scope, name, version, token_hash, expires_at)
            VALUES (\(bind: UUID()), \(bind: registration), \(bind: org), \(bind: packageID), \(bind: epoch),
                    'acme', 'tool', \(bind: version), \(bind: token.hash), \(bind: Date().addingTimeInterval(120)))
            """).run()
        return (token.plaintext, registration)
    }

    func testTrustedPublishingOnlyPublishesBoundReleaseAndDoesNotGrantPrivateRead() async throws {
        try await withE2EApp { app, org in
            let first = try await self.trustedPublishFixture(app, org: org, version: "1.0.0")
            try await app.register(collection: LoginController())
            try await app.test(.POST, "login", headers: ["Authorization": "Bearer \(first.token)"]) { response async in
                XCTAssertEqual(response.status, .ok)
            }
            try await self.requestPublish(app, version: "2.0.0", asynchronous: false, expected: .forbidden, token: first.token)
            try await self.requestPublish(app, asynchronous: false, expected: .created, token: first.token)
            try await app.test(.GET, "acme/tool", headers: ["Accept": "application/vnd.swift.registry.v1+json",
                "Authorization": "Bearer \(first.token)"]) { response async in
                XCTAssertEqual(response.status, .notFound)
            }

            let second = try await self.trustedPublishFixture(app, org: org, version: "2.0.0")
            try await self.requestPublish(app, version: "2.0.0", token: second.token)
            let job = try await self.queued(app)
            let jobPath = "publish-jobs/\(try job.requireID())"
            let peer = try await self.trustedPublishFixture(app, org: org, version: "2.0.0")
            try await app.test(.GET, jobPath, headers: ["Authorization": "Bearer \(peer.token)"]) { response async in
                XCTAssertEqual(response.status, .notFound)
            }
            try await self.tick(app, allowTrustedPublishing: true)
            try await app.test(.GET, jobPath, headers: ["Authorization": "Bearer \(second.token)"]) { response async in
                XCTAssertEqual(response.status, .movedPermanently)
                XCTAssertEqual(response.headers.first(name: .location), job.releaseURL)
            }
        }
    }

    func testTrustedPublishingRechecksRegistrationAtQueueExecutionAndFinalPersistence() async throws {
        try await withE2EApp { app, org in
            let first = try await self.trustedPublishFixture(app, org: org, version: "1.0.0")
            try await self.requestPublish(app, token: first.token)
            let job = try await self.queued(app)
            let db = app.db
            let sql = try PublishJobs.sql(db)
            try await sql.raw("""
                UPDATE trusted_publisher_registrations SET disabled_at = now() WHERE id = \(bind: first.registration)
                """).run()
            try await self.tick(app, allowTrustedPublishing: true)
            try await self.assertFailedUnpublished(app, job: job, status: 403)

            let second = try await self.trustedPublishFixture(app, org: org, version: "2.0.0")
            let store = try self.stagingStore(app)
            app.artifactStoreFactory = { _ in
                MutatingPublishStore(base: store) {
                    try await PublishJobs.sql(db).raw("""
                        UPDATE trusted_publisher_registrations SET disabled_at = now() WHERE id = \(bind: second.registration)
                        """).run()
                }
            }
            try await self.requestPublish(app, version: "2.0.0", asynchronous: false, expected: .forbidden, token: second.token)
            let versions = try await Release.query(on: app.db).count()
            XCTAssertEqual(versions, 0)
        }
    }

    func testAsyncAcceptedThenRedirectAndSynchronousDefaultRemains201() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app, version: "2.0.0", asynchronous: false, expected: .created)
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            try await self.status(app, job: job, expected: .accepted)
            try await self.tick(app)
            try await self.status(app, job: job, expected: .movedPermanently)
            let store = try self.stagingStore(app)
            do { _ = try await store.open(storageKey: try XCTUnwrap(job.stagingKey), range: nil); XCTFail("staging retained") }
            catch let error as ArtifactStoreError { XCTAssertEqual(error, .objectNotFound) }
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish").count()
            XCTAssertEqual(audits, 2)
            try await self.status(app, job: job, expected: .conflict, method: .DELETE)
        }
    }
    func testAsyncArchiveFailureMatchesSynchronousStatusAndDetail() async throws {
        try await withE2EApp { app, _ in
            let bytes: [UInt8] = [0, 1, 2]
            let expected: RegistryProblem
            do {
                _ = try ArchiveValidator.validate(bytes, inflate: ZlibInflate.zipInflate)
                return XCTFail("invalid fixture accepted")
            } catch let error as ArchiveValidationError { expected = PublishErrorMapper.problem(for: error) }
            try await self.requestPublish(app, asynchronous: false, bytes: bytes, expected: HTTPResponseStatus(statusCode: expected.status), detail: expected.detail)
            try await self.requestPublish(app, bytes: bytes)
            let job = try await self.queued(app)
            try await self.tick(app)
            try await self.status(app, job: job, expected: HTTPResponseStatus(statusCode: expected.status), detail: expected.detail)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish.rejected").count()
            XCTAssertEqual(audits, 2)
            let attempts = try await PublishJob.find(job.requireID(), on: app.db)?.attempts
            XCTAssertEqual(attempts, 1)
            try await self.requestPublish(app)
        }
    }
    func testAsyncMetadataIsRejectedImmediatelyAndWorkerUsesSameValidation() async throws {
        try await withE2EApp { app, _ in
            let invalid = #"{"author":"invalid"}"#
            try await self.requestPublish(app, asynchronous: false, metadata: invalid, expected: .unprocessableEntity)
            try await self.requestPublish(app, metadata: invalid, expected: .unprocessableEntity)
            let count = try await PublishJob.query(on: app.db).count()
            XCTAssertEqual(count, 0)
            try await self.requestPublish(app, metadata: "{}")
            let job = try await self.queued(app)
            // Persistence-corruption fixture checks defensive validation in the worker too.
            var payload = try JSONSerialization.jsonObject(with: Data(job.inputJSON.utf8)) as! [String: Any]
            payload["metadata"] = invalid
            job.inputJSON = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
            try await job.update(on: app.db)
            let expected: String
            do { _ = try ReleaseMetadata.validate(Array(invalid.utf8)); return XCTFail("invalid fixture accepted") }
            catch let error as ReleaseMetadata.ValidationError { expected = error.detail }
            try await self.tick(app)
            try await self.status(app, job: job, expected: .unprocessableEntity, detail: expected)
        }
    }
    func testAsyncCancelQueuedDeletesStagingAndRetainsGoneTombstone() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            let job = try await self.queued(app), key = try XCTUnwrap(job.stagingKey)
            try await self.status(app, job: job, expected: .noContent, method: .DELETE)
            try await self.status(app, job: job, expected: .gone)
            let store = try self.stagingStore(app)
            do { _ = try await store.open(storageKey: key, range: nil); XCTFail("staging retained") }
            catch let error as ArtifactStoreError { XCTAssertEqual(error, .objectNotFound) }
            try await self.tick(app)
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
            // Cancellation frees the active-version uniqueness slot.
            try await self.requestPublish(app)
        }
    }
    func testAsyncDuplicateAndSynchronousPublishDuringQueueReturn409() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            try await self.requestPublish(app, expected: .conflict)
            try await self.requestPublish(app, asynchronous: false, expected: .conflict)
            let count = try await PublishJob.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }
    func testAsyncOrganizationQueueLimitDoesNotAffectSynchronousPublish() async throws {
        try await withE2EApp { app, _ in
            app.publishQueueLimits.organization = 1
            try await self.requestPublish(app)
            try await self.requestPublish(app, version: "2.0.0", expected: .serviceUnavailable)
            try await self.requestPublish(app, version: "2.0.0", asynchronous: false, expected: .created)
        }
    }
    func testAsyncGlobalQueueLimitReturns503() async throws {
        try await withE2EApp { app, _ in
            app.publishQueueLimits.total = 1
            try await self.requestPublish(app)
            try await self.requestPublish(app, version: "2.0.0", expected: .serviceUnavailable)
        }
    }
    func testAsyncProcessingStatusAndCancelConflictThenRestartRecovery() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            let worker = AsyncPublishJob(database: app.db, store: try self.stagingStore(app))
            try await app.db.transaction { tx in try await worker.run(tx) }
            let job = try await self.queued(app)
            XCTAssertEqual(job.state, "processing")
            try await self.status(app, job: job, expected: .accepted)
            try await self.status(app, job: job, expected: .conflict, method: .DELETE)
            job.updatedAt = Date().addingTimeInterval(-1800)
            try await job.update(on: app.db)
            try await self.tick(app)
            // Old worker cannot overwrite the recovered success or recreate its release.
            try await worker.afterRun()
            try await self.status(app, job: job, expected: .movedPermanently)
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 1)
        }
    }
    func testAsyncOtherOrganizationCannotReadOrCancelStatus() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            let other = try Organization(name: "Other", slug: "other")
            try await other.create(on: app.db)
            let otherID = try other.requireID()
            app.publishAuthenticatorFactory = { _ in StubAuth(identity: PublishIdentity(organizationID: otherID,
                actorLabel: "other-ci", organizationLabel: "other", scopes: [.read, .write])) }
            try await self.status(app, job: job, expected: .notFound)
            try await self.status(app, job: job, expected: .notFound, method: .DELETE)
        }
    }
    private struct UnavailableQueueStore: ArtifactStore {
        let base: any ArtifactStore
        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject { throw ArtifactStoreError.storageUnavailable }
        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws { try await base.put(storageKey: storageKey, bytes: bytes, contentType: contentType) }
        func deleteStaging(storageKey: String) async throws { try await base.deleteStaging(storageKey: storageKey) }
    }
    func testAsyncTransientStorageFailureStopsAtRetryLimitAndCleansStaging() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            let failing = UnavailableQueueStore(base: try self.stagingStore(app))
            for attempt in 1...3 {
                try await self.tick(app, store: failing)
                let current = try await PublishJob.find(job.requireID(), on: app.db)
                XCTAssertEqual(current?.attempts, attempt)
                XCTAssertEqual(current?.state, attempt < 3 ? "queued" : "failed")
                if attempt < 3, let current {
                    current.availableAt = Date().addingTimeInterval(-1)
                    try await current.update(on: app.db)
                }
            }
            try await self.status(app, job: job, expected: .internalServerError)
            try await self.tick(app, store: failing)
            let current = try await PublishJob.find(job.requireID(), on: app.db)
            XCTAssertEqual(current?.attempts, 3)
            XCTAssertNil(current?.stagingKey)
        }
    }
    func testAsyncConcurrencyLimitAndExpiredRowsCleanup() async throws {
        try await withE2EApp { app, _ in
            app.publishQueueLimits.concurrency = 1
            try await self.requestPublish(app)
            try await self.requestPublish(app, version: "2.0.0")
            let worker = AsyncPublishJob(database: app.db, store: try self.stagingStore(app), limits: app.publishQueueLimits)
            try await app.db.transaction { tx in try await worker.run(tx) }
            let processing = try await PublishJob.query(on: app.db).filter(\.$state == "processing").count()
            XCTAssertEqual(processing, 1)
            try await worker.afterRun()
            let terminal = try await PublishJob.query(on: app.db).filter(\.$state == "succeeded").first()
            let job = try XCTUnwrap(terminal)
            job.expiresAt = Date().addingTimeInterval(-1)
            try await job.update(on: app.db)
            try await self.tick(app)
            let deleted = try await PublishJob.find(job.requireID(), on: app.db)
            XCTAssertNil(deleted)
        }
    }

    func testAsyncStaleFinalAttemptFailsWithoutAnotherPublish() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            job.state = "processing"; job.attempts = 3; job.lease = UUID()
            job.updatedAt = Date().addingTimeInterval(-1800)
            try await job.update(on: app.db)
            try await self.tick(app)
            try await self.status(app, job: job, expected: .internalServerError)
            let current = try await PublishJob.find(job.requireID(), on: app.db)
            XCTAssertEqual(current?.attempts, 3)
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
        }
    }
    private struct UndeletableQueueStore: ArtifactStore {
        let base: any ArtifactStore
        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject { try await base.open(storageKey: storageKey, range: range) }
        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws { try await base.put(storageKey: storageKey, bytes: bytes, contentType: contentType) }
        func deleteStaging(storageKey: String) async throws { throw ArtifactStoreError.storageUnavailable }
    }
    func testAsyncCleanupFailureRetainsOwnerUntilReaperConfirmsDeletion() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            let original = try await self.queued(app)
            do {
                try await self.tick(app, store: UndeletableQueueStore(base: try self.stagingStore(app)))
                XCTFail("cleanup must report failure")
            } catch let error as ArtifactStoreError { XCTAssertEqual(error, .storageUnavailable) }
            let persisted = try await PublishJob.find(original.requireID(), on: app.db)
            let job = try XCTUnwrap(persisted)
            XCTAssertEqual(job.state, "succeeded")
            XCTAssertNotNil(job.stagingKey)
            job.updatedAt = Date().addingTimeInterval(-1800)
            job.expiresAt = Date().addingTimeInterval(-1)
            try await job.update(on: app.db)
            try await self.tick(app)
            let deleted = try await PublishJob.find(job.requireID(), on: app.db)
            XCTAssertNil(deleted)
        }
    }
    func testAsyncPublishJobMigrationRevertsAndRecreates() async throws {
        try await withE2EApp { app, _ in
            let migration = CreatePublishJob()
            try await migration.revert(on: app.db)
            let row = try await PublishJobs.sql(app.db).raw("SELECT to_regclass('publish_jobs') IS NULL AS absent").first()
            XCTAssertEqual(try row?.decode(column: "absent", as: Bool.self), true)
            try await migration.prepare(on: app.db)
            try await self.requestPublish(app)
        }
    }

    func testAsyncRestartWaitsForPreviousArtifactClaimThenResumes() async throws {
        try await withE2EApp { app, _ in
            try await self.requestPublish(app)
            let job = try await self.queued(app)
            let input = try JSONDecoder().decode(QueuedPublishInput.self, from: Data(job.inputJSON.utf8))
            let coordinates = PublishCoordinates(scope: try Scope(job.scope), name: try PackageName(job.name), version: try SemanticVersion(job.version))
            let key = PublishController.storageKey(coordinates, checksum: input.archiveChecksum)
            let claims = try ArtifactStorageClaims(database: app.db)
            let claim = try await claims.beginPublishing(storageKey: key)
            XCTAssertNotNil(claim)
            job.state = "processing"; job.lease = UUID(); job.attempts = 1
            job.updatedAt = Date().addingTimeInterval(-1800)
            try await job.update(on: app.db)
            try await self.tick(app)
            let pending = try await PublishJob.find(job.requireID(), on: app.db)
            XCTAssertEqual(pending?.state, "queued")
            XCTAssertEqual(pending?.attempts, 1)
            guard let pending else { return XCTFail("missing pending job") }
            try await PublishJobs.sql(app.db).raw("UPDATE artifact_storage_claims SET lease_expires_at = clock_timestamp() - INTERVAL '1 second' WHERE storage_key = \(bind: key)").run()
            pending.availableAt = Date().addingTimeInterval(-1)
            try await pending.update(on: app.db)
            try await self.tick(app)
            try await self.status(app, job: job, expected: .movedPermanently)
        }
    }

}
