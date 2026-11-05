import XCTVapor
import NIOCore
@testable import RegistryAPI
import RegistryCore

/// SE-0391 `PUT /{scope}/{name}/{version}` 엔드포인트를 **DB/S3 없이** 검증한다(스텁 PublishStore +
/// InMemoryArtifactStore + 스텁 인증기). 실제 deflate ZIP 픽스처로 검증·추출·체크섬·put·201까지 전 경로를 탄다.
final class PublishRouteTests: XCTestCase {
    // FIX3: MyPkg/Package.swift(deflate) + Package@swift-5.10.swift + 소스. ArchiveValidator/ManifestExtractor 통과.
    private static let archiveBase64 = "UEsDBBQAAAAIAAAAIQAGl3B/UAAAAFoAAAATAAAATXlQa2cvUGFja2FnZS5zd2lmdNPXVyguz0wr0S3Jz88p1i1LLSrOzM+zMtWz5MrMLcgvKlEISEzOTkxPdUktTi7KLCgBynLlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAATXlQa2cvUGFja2FnZUBzd2lmdC01LjEwLnN3aWZ009dXKC7PTCvRLcnPzynWLUstKs7Mz7My1TM04MrMLcgvKlEISEzOTkxPdUktTi7KLCgBSnPlpJYoFECEFWxhCjTyEnNTrRSUfCsDstOVNLkAUEsDBBQAAAAIAAAAIQA9qTadGQAAABcAAAAfAAAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdCsoTcrJTFbISS1RSMwrLk8tUrBVMDHiAgBQSwECFAMUAAAACAAAACEABpdwf1AAAABaAAAAEwAAAAAAAAAAAAAApIEAAAAATXlQa2cvUGFja2FnZS5zd2lmdFBLAQIUAxQAAAAIAAAAIQCLBqwwUQAAAFsAAAAeAAAAAAAAAAAAAACkgYEAAABNeVBrZy9QYWNrYWdlQHN3aWZ0LTUuMTAuc3dpZnRQSwECFAMUAAAACAAAACEAPak2nRkAAAAXAAAAHwAAAAAAAAAAAAAApIEOAQAATXlQa2cvU291cmNlcy9NeVBrZy9NeVBrZy5zd2lmdFBLBQYAAAAAAwADANoAAABkAQAAAAA="
    private static var archiveBytes: [UInt8] { Array(Data(base64Encoded: archiveBase64)!) }

    // MARK: - Stubs

    struct StubAuthenticator: PublishAuthenticator {
        var identity: PublishIdentity
        func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity { identity }
    }

    actor StubPublishStore: PublishStore {
        private(set) var inputs: [PublishInput] = []
        let reserveError: PublishStoreError?
        let error: PublishStoreError?
        init(reserveError: PublishStoreError? = nil, error: PublishStoreError? = nil) {
            self.reserveError = reserveError
            self.error = error
        }
        func reserve(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws {
            if let reserveError { throw reserveError }
        }
        func publish(_ input: PublishInput, storingArchive: @Sendable () async throws -> Void) async throws -> SigningPolicyEvaluation {
            try await storingArchive()
            if let error { throw error }
            inputs.append(input)
            return .allow
        }
        var callCount: Int { inputs.count }
        var last: PublishInput? { inputs.last }
    }

    // MARK: - Harness

    private func withPublishApp(
        limits: ArchiveLimits = .resolved { Environment.get($0) },
        identity: PublishIdentity = PublishIdentity(actorLabel: "ci", scopes: [.read, .write]),
        artifactStore: InMemoryArtifactStore,
        publishStore: (any PublishStore)?,
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.registryBaseURL = "https://registry.test"
            let audit = CapturingAuditLog()
            app.auditLogFactory = { _ in audit }
            app.publishAuthenticatorFactory = { _ in StubAuthenticator(identity: identity) }
            app.artifactStoreFactory = { _ in artifactStore }
            if let publishStore { app.publishStoreFactory = { _ in publishStore } }
            let registry = RegistryRouting.group(app)
            try registry.register(collection: PublishController(limits: limits))
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private static let boundary = "swiftregistrytestboundary"

    /// 수동 multipart/form-data 본문을 만든다 — filename·Content-Transfer-Encoding·필드명을 명시 제어해
    /// SE-0391 변형(filename 생략, base64 CTE)을 테스트할 수 있다(Vapor File 인코더는 항상 filename·binary).
    private func encodeArchive(
        _ req: inout XCTHTTPRequest,
        bytes: [UInt8] = PublishRouteTests.archiveBytes,
        bearer: String? = "tok",
        fieldName: String = "source-archive",
        filename: String? = "archive.zip",
        contentTransferEncoding: String? = nil
    ) {
        if let bearer { req.headers.bearerAuthorization = .init(token: bearer) }
        req.headers.contentType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": Self.boundary])
        var header = "--\(Self.boundary)\r\nContent-Disposition: form-data; name=\"\(fieldName)\""
        if let filename { header += "; filename=\"\(filename)\"" }
        header += "\r\nContent-Type: application/zip\r\n"
        if let contentTransferEncoding { header += "Content-Transfer-Encoding: \(contentTransferEncoding)\r\n" }
        header += "\r\n"
        var buffer = ByteBuffer()
        buffer.writeString(header)
        buffer.writeBytes(bytes)
        buffer.writeString("\r\n--\(Self.boundary)--\r\n")
        req.body = buffer
    }

    // MARK: - Tests

    func testArchiveLimitViolationsReturn413BeforeStorage() async throws {
        let settings = [
            ["PUBLISH_MAX_ARCHIVE_BYTES": "1"],
            ["PUBLISH_MAX_FILE_COUNT": "2"],
            ["PUBLISH_MAX_FILE_UNCOMPRESSED_BYTES": "1"],
            ["PUBLISH_MAX_UNCOMPRESSED_BYTES": "1"],
            ["PUBLISH_MAX_COMPRESSION_RATIO": "1", "PUBLISH_MIN_RATIO_CHECK_COMPRESSED_BYTES": "1"],
        ]
        for setting in settings {
            let artifacts = InMemoryArtifactStore()
            let store = StubPublishStore()
            try await withPublishApp(limits: .resolved { setting[$0] }, artifactStore: artifacts, publishStore: store) { app in
                try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in self.encodeArchive(&req) }) { res async in
                    XCTAssertEqual(res.status, .payloadTooLarge, "\(setting)")
                    do {
                        let value = try JSONSerialization.jsonObject(with: Data(res.body.string.utf8))
                        let normalized = try JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)
                        XCTAssertFalse(String(decoding: normalized, as: UTF8.self).contains("MyPkg/Package.swift"), "\(setting)")
                    } catch {
                        XCTFail("Expected JSON problem response")
                    }
                }
            }
            let puts = await artifacts.putCount
            let publishes = await store.callCount
            XCTAssertEqual(puts, 0, "\(setting)")
            XCTAssertEqual(publishes, 0, "\(setting)")
        }
    }

    func testZipSlipArchiveIsRejectedBeforeStorage() async throws {
        // 코어 검증(zipSlipRejected)이 실제 publish route 경계에서도 저장 전에 적용되는지 확인한다(#124 체크리스트).
        let zip = ZipArchive.make(files: [
            (name: "Package.swift", content: Array("// swift-tools-version:5.9\n".utf8)),
            (name: "../evil.txt", content: [1]),
        ])
        let artifacts = InMemoryArtifactStore()
        let store = StubPublishStore()
        try await withPublishApp(artifactStore: artifacts, publishStore: store) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in self.encodeArchive(&req, bytes: zip) }) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
        let puts = await artifacts.putCount
        let publishes = await store.callCount
        XCTAssertEqual(puts, 0)
        XCTAssertEqual(publishes, 0)
    }

    func testPublishSucceedsWith201AndLocation() async throws {
        let artifactStore = InMemoryArtifactStore()
        let publishStore = StubPublishStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: publishStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .created)
                XCTAssertEqual(res.headers.first(name: .location), "https://registry.test/acme/tool/1.0.0")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
        }
        // 아티팩트가 콘텐츠 주소 키로 저장되고, 영속 스토어가 올바른 좌표/체크섬으로 호출됐다.
        let putCount = await artifactStore.putCount
        XCTAssertEqual(putCount, 1)
        let calls = await publishStore.callCount
        XCTAssertEqual(calls, 1)
        let input = await publishStore.last
        XCTAssertEqual(input?.coordinates.scope.value, "acme")
        XCTAssertEqual(input?.coordinates.name.value, "tool")
        XCTAssertEqual(input?.coordinates.version.precedenceDescription, "1.0.0")
        XCTAssertEqual(input?.byteSize, Self.archiveBytes.count)
        XCTAssertEqual(input?.storageKey.hasPrefix("acme/tool/1.0.0/source-archive-"), true)
        let stored = await artifactStore.stored(input!.storageKey)
        XCTAssertEqual(stored, Self.archiveBytes)
    }

    func testVisibilityHeaderThreadsToPublishInput() async throws {
        // 명시 public 헤더 → input.visibility == .public.
        let publicStore = StubPublishStore()
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: publicStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
                req.headers.replaceOrAdd(name: "X-Swift-Registry-Visibility", value: "public")
            }) { res async in
                XCTAssertEqual(res.status, .created)
            }
        }
        let publicVis = await publicStore.last?.visibility
        XCTAssertEqual(publicVis, .public)

        // 헤더 부재 → 기본 private(fail-safe).
        let defaultStore = StubPublishStore()
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: defaultStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .created)
            }
        }
        let defaultVis = await defaultStore.last?.visibility
        XCTAssertEqual(defaultVis, .private)

        // 미지의 값 → private(fail-safe).
        let bogusStore = StubPublishStore()
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: bogusStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
                req.headers.replaceOrAdd(name: "X-Swift-Registry-Visibility", value: "bogus")
            }) { res async in
                XCTAssertEqual(res.status, .created)
            }
        }
        let bogusVis = await bogusStore.last?.visibility
        XCTAssertEqual(bogusVis, .private)
    }

    func testMissingSourceArchiveFieldReturns422() async throws {
        let artifactStore = InMemoryArtifactStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req, fieldName: "metadata")   // source-archive 파트 부재
            }) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
        let putCount = await artifactStore.putCount
        XCTAssertEqual(putCount, 0)   // 검증 실패 → 저장하지 않음.
    }

    func testMalformedArchiveReturns422() async throws {
        let artifactStore = InMemoryArtifactStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req, bytes: [0x00, 0x01, 0x02, 0x03])
            }) { res async in
                XCTAssertEqual(res.status, .unprocessableEntity)
            }
        }
        let putCount = await artifactStore.putCount
        XCTAssertEqual(putCount, 0)
    }

    func testDuplicateVersionReturns409() async throws {
        let artifactStore = InMemoryArtifactStore()
        let publishStore = StubPublishStore(error: .duplicateVersion)
        try await withPublishApp(artifactStore: artifactStore, publishStore: publishStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .conflict)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testNoWriteScopeReturns403() async throws {
        let readOnly = PublishIdentity(actorLabel: "ro", scopes: [.read])
        try await withPublishApp(identity: readOnly, artifactStore: InMemoryArtifactStore(), publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
    }

    func testMissingCredentialsReturns401() async throws {
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req, bearer: nil)   // Authorization 없음
            }) { res async in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer, Basic realm=\"swift-registry\"")
            }
        }
    }

    func testInvalidVersionReturns400() async throws {
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/not-a-version", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .badRequest)
            }
        }
    }

    func testArtifactStorePutFailureReturns500AndDoesNotPersist() async throws {
        // 스토리지 put 실패 → fail-closed 500이며, 영속(DB)은 호출되지 않는다(저장 없는 DB 행 방지).
        let artifactStore = InMemoryArtifactStore(failPut: true)
        let publishStore = StubPublishStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: publishStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .internalServerError)
            }
        }
        let calls = await publishStore.callCount
        XCTAssertEqual(calls, 0)   // put 실패 후 영속 단락.
    }

    func testSourceArchiveWithoutFilenameSucceeds() async throws {
        // SE-0391은 source-archive 파트에 filename을 요구하지 않는다 — filename 없이도 수용해야 한다
        // (Vapor File 디코딩은 filename이 없으면 거부했다).
        let artifactStore = InMemoryArtifactStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req, filename: nil)
            }) { res async in
                XCTAssertEqual(res.status, .created)
            }
        }
        let putCount = await artifactStore.putCount
        XCTAssertEqual(putCount, 1)
    }

    func testBase64TransferEncodingIsDecoded() async throws {
        // Content-Transfer-Encoding: base64(SE-0391 예시)면 디코드해 ZIP으로 검증·저장해야 한다.
        let artifactStore = InMemoryArtifactStore()
        let publishStore = StubPublishStore()
        let base64Bytes = Array(Data(Self.archiveBytes).base64EncodedString().utf8)
        try await withPublishApp(artifactStore: artifactStore, publishStore: publishStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req, bytes: base64Bytes, contentTransferEncoding: "base64")
            }) { res async in
                XCTAssertEqual(res.status, .created)
            }
        }
        // 저장된 바이트는 **디코드된** 원본 아카이브여야 한다(base64 ASCII가 아님).
        let input = await publishStore.last
        let stored = await artifactStore.stored(input!.storageKey)
        XCTAssertEqual(stored, Self.archiveBytes)
    }

    func testReserveDuplicateReturns409BeforePut() async throws {
        // 사전 점검(reserve)에서 중복이면 put·영속 이전에 409 — 기존 버전 스팸으로 미참조 객체가 쌓이지 않는다.
        let artifactStore = InMemoryArtifactStore()
        let publishStore = StubPublishStore(reserveError: .duplicateVersion)
        try await withPublishApp(artifactStore: artifactStore, publishStore: publishStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .conflict)
            }
        }
        let putCount = await artifactStore.putCount
        let calls = await publishStore.callCount
        XCTAssertEqual(putCount, 0)   // put하지 않음
        XCTAssertEqual(calls, 0)      // publish 도달 안 함
    }

    func testReserveScopeForbiddenReturns403BeforePut() async throws {
        // 인가는 put 이전(reserve)에 평가된다 — 미소유 scope면 아티팩트를 쓰지 않고 403.
        let artifactStore = InMemoryArtifactStore()
        let publishStore = StubPublishStore(reserveError: .scopeForbidden)
        try await withPublishApp(artifactStore: artifactStore, publishStore: publishStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
        let putCount = await artifactStore.putCount
        let calls = await publishStore.callCount
        XCTAssertEqual(putCount, 0)   // put하지 않음
        XCTAssertEqual(calls, 0)      // publish 도달 안 함
    }

    func testWrongContentTypeReturns415() async throws {
        // multipart/form-data가 아닌 Content-Type → 415(모든 디코드 실패를 422로 뭉개지 않는다).
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
                req.headers.contentType = .json
                req.body = ByteBuffer(bytes: Self.archiveBytes)
            }) { res async in
                XCTAssertEqual(res.status, .unsupportedMediaType)
            }
        }
    }

    func testPublishStoreNotConfiguredFailsClosed() async throws {
        // 발행 스토어 미구성 → fail-closed 500, 그리고 put은 그 전에 차단되어 고아 객체가 생기지 않는다.
        let artifactStore = InMemoryArtifactStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: nil) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .internalServerError)
            }
        }
        let putCount = await artifactStore.putCount
        XCTAssertEqual(putCount, 0)
    }
}
