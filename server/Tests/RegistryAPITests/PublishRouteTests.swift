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
        func authenticate(bearer: String) async throws -> PublishIdentity { identity }
    }

    actor StubPublishStore: PublishStore {
        private(set) var inputs: [PublishInput] = []
        let error: PublishStoreError?
        init(error: PublishStoreError? = nil) { self.error = error }
        func publish(_ input: PublishInput) async throws {
            if let error { throw error }
            inputs.append(input)
        }
        var callCount: Int { inputs.count }
        var last: PublishInput? { inputs.last }
    }

    // MARK: - Harness

    private func withPublishApp(
        identity: PublishIdentity = PublishIdentity(actorLabel: "ci", scopes: [.read, .write]),
        artifactStore: InMemoryArtifactStore,
        publishStore: (any PublishStore)?,
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.registryBaseURL = "https://registry.test"
            app.publishAuthenticatorFactory = { _ in StubAuthenticator(identity: identity) }
            app.artifactStoreFactory = { _ in artifactStore }
            if let publishStore { app.publishStoreFactory = { _ in publishStore } }
            let registry = RegistryRouting.group(app)
            try registry.register(collection: PublishController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func encodeArchive(_ req: inout XCTHTTPRequest, bytes: [UInt8] = PublishRouteTests.archiveBytes, bearer: String? = "tok") throws {
        if let bearer { req.headers.bearerAuthorization = .init(token: bearer) }
        let file = File(data: ByteBuffer(bytes: bytes), filename: "archive.zip")
        try req.content.encode(PublishController.PublishForm(sourceArchive: file), as: .formData)
    }

    // MARK: - Tests

    func testPublishSucceedsWith201AndLocation() async throws {
        let artifactStore = InMemoryArtifactStore()
        let publishStore = StubPublishStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: publishStore) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                try self.encodeArchive(&req)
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

    func testMissingSourceArchiveFieldReturns422() async throws {
        struct EmptyForm: Content {}
        let artifactStore = InMemoryArtifactStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                req.headers.bearerAuthorization = .init(token: "tok")
                try req.content.encode(EmptyForm(), as: .formData)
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
                try self.encodeArchive(&req, bytes: [0x00, 0x01, 0x02, 0x03])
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
                try self.encodeArchive(&req)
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
                try self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .forbidden)
            }
        }
    }

    func testMissingCredentialsReturns401() async throws {
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                try self.encodeArchive(&req, bearer: nil)   // Authorization 없음
            }) { res async in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: "WWW-Authenticate"), "Bearer")
            }
        }
    }

    func testInvalidVersionReturns400() async throws {
        try await withPublishApp(artifactStore: InMemoryArtifactStore(), publishStore: StubPublishStore()) { app in
            try await app.test(.PUT, "acme/tool/not-a-version", beforeRequest: { req in
                try self.encodeArchive(&req)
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
                try self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .internalServerError)
            }
        }
        let calls = await publishStore.callCount
        XCTAssertEqual(calls, 0)   // put 실패 후 영속 단락.
    }

    func testPublishStoreNotConfiguredFailsClosed() async throws {
        // 발행 스토어 미구성 → fail-closed 500, 그리고 put은 그 전에 차단되어 고아 객체가 생기지 않는다.
        let artifactStore = InMemoryArtifactStore()
        try await withPublishApp(artifactStore: artifactStore, publishStore: nil) { app in
            try await app.test(.PUT, "acme/tool/1.0.0", beforeRequest: { req in
                try self.encodeArchive(&req)
            }) { res async in
                XCTAssertEqual(res.status, .internalServerError)
            }
        }
        let putCount = await artifactStore.putCount
        XCTAssertEqual(putCount, 0)
    }
}
