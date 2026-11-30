import XCTVapor
import NIOCore
@testable import RegistryAPI
import RegistryCore
import RegistryTestSupport

/// SE-0292 §4.4 소스 아카이브 다운로드 라우트를 **DB 없이·S3 없이** 검증한다(InMemoryPackageQuery +
/// ReadFixtures + StubArtifactStore + 고정 base URL).
final class SourceArchiveRouteTests: XCTestCase {
    private static let storageKey = "demo/example/1.0.0/source-archive.zip"
    private static let archiveBytes = [UInt8](repeating: UInt8(ascii: "Z"), count: 2048)   // byteSize 2048과 일치
    private static let checksumHex = String(repeating: "a", count: 64)

    /// DB/S3 없는 ArtifactStore 스텁. storageKey→전체 바이트 맵에서 range를 잘라 스트리밍한다.
    struct StubArtifactStore: ArtifactStore {
        let objects: [String: [UInt8]]
        var failWith: ArtifactStoreError?

        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
            if let failWith { throw failWith }
            guard let full = objects[storageKey] else { throw ArtifactStoreError.objectNotFound }
            let slice: [UInt8]
            if let range {
                slice = Array(full[Int(range.start)...min(Int(range.end), full.count - 1)])
            } else {
                slice = full
            }
            var buffer = ByteBuffer()
            buffer.writeBytes(slice)
            return ArtifactObject(stream: ArtifactByteStream(buffers: [buffer]), byteCount: Int64(slice.count))
        }

        // 읽기 라우트 픽스처라 쓰기는 사용하지 않는다(발행 경로 테스트는 InMemoryArtifactStore를 쓴다).
        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {}
    }

    private func withArchive(
        store: any ArtifactStore = StubArtifactStore(objects: [SourceArchiveRouteTests.storageKey: SourceArchiveRouteTests.archiveBytes]),
        _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            app.packageQueryFactory = { _ in ReadFixtures.query }
            app.registryBaseURL = "https://registry.test"
            app.artifactStoreFactory = { _ in store }
            app.transferLedgerFactory = { _ in SuccessfulTransferLedger() }
            let registry = RegistryRouting.group(app)
            try registry.register(collection: PackageController())
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    // MARK: - 200 full

    func testFullDownload() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip") { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/zip")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                XCTAssertEqual(res.headers.first(name: .contentDisposition), "attachment; filename=\"demo.example@1.0.0.zip\"")
                XCTAssertEqual(res.headers.first(name: .acceptRanges), "bytes")
                XCTAssertEqual(res.headers.first(name: .eTag), "\"\(Self.checksumHex)\"")
                let expectedDigest = Checksum.sha256HexToBase64(Self.checksumHex)
                XCTAssertEqual(res.headers.first(name: "Digest"), "sha-256=\(expectedDigest!)")
                XCTAssertEqual(res.body.readableBytes, 2048)
                XCTAssertFalse(res.headers.first(name: .cacheControl)?.contains("immutable") ?? true)
            }
        }
    }

    func testDownloadServesWithoutAcceptHeader() async throws {
        // .zip 경로 suffix가 표현 선택자 — Accept 없이도 415 없이 서빙(415 게이트 없음).
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip") { res async in
                XCTAssertEqual(res.status, .ok)
            }
        }
    }

    func testMismatchedAcceptStillServesZip() async throws {
        // 경로 확장자가 표현을 선택하므로 비매칭 Accept(text/html)도 406이 아니라 200으로 서빙.
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip", headers: ["Accept": "text/html"]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/zip")
            }
        }
    }

    func testByteCountMismatchReturns500() async throws {
        // 스토어가 알려준 길이가 descriptor 기대치와 다르면(데이터 드리프트) under-run 대신 500으로 단락.
        struct WrongCountStore: ArtifactStore {
            func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
                var buffer = ByteBuffer()
                buffer.writeBytes([UInt8](repeating: 0, count: 10))
                return ArtifactObject(stream: ArtifactByteStream(buffers: [buffer]), byteCount: 10)   // descriptor는 2048
            }
            func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {}
        }
        try await withArchive(store: WrongCountStore()) { app in
            try await app.test(.GET, "demo/example/1.0.0.zip") { res async in
                XCTAssertEqual(res.status, .internalServerError)
            }
        }
    }

    // MARK: - 206 range

    func testByteRange() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip", headers: ["Range": "bytes=0-99"]) { res async in
                XCTAssertEqual(res.status, .partialContent)
                XCTAssertEqual(res.headers.first(name: .contentRange), "bytes 0-99/2048")
                XCTAssertEqual(res.body.readableBytes, 100)
                XCTAssertNil(res.headers.first(name: "Digest"))   // 부분 응답엔 전체 Digest 생략.
            }
        }
    }

    func testSuffixAndOpenEndedRange() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip", headers: ["Range": "bytes=-100"]) { res async in
                XCTAssertEqual(res.status, .partialContent)
                XCTAssertEqual(res.headers.first(name: .contentRange), "bytes 1948-2047/2048")
                XCTAssertEqual(res.body.readableBytes, 100)
            }
            try await app.test(.GET, "demo/example/1.0.0.zip", headers: ["Range": "bytes=2000-"]) { res async in
                XCTAssertEqual(res.status, .partialContent)
                XCTAssertEqual(res.headers.first(name: .contentRange), "bytes 2000-2047/2048")
                XCTAssertEqual(res.body.readableBytes, 48)
            }
        }
    }

    func testUnsatisfiableRangeReturns416() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip", headers: ["Range": "bytes=5000-6000"]) { res async throws in
                XCTAssertEqual(res.status, .rangeNotSatisfiable)
                XCTAssertEqual(res.headers.first(name: .contentRange), "bytes */2048")
                XCTAssertEqual(res.headers.first(name: .acceptRanges), "bytes")
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem.status, 416)
                XCTAssertEqual(problem.instance, "/demo/example/1.0.0.zip")
                XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
            }
        }
    }

    func testMalformedRangeIgnoredServesFull() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip", headers: ["Range": "bananas"]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.body.readableBytes, 2048)
            }
        }
    }

    // MARK: - 404 / 410

    func testNoArtifactRowReturns404() async throws {
        // 1.1.0 픽스처는 sourceArchiveStorageKey 미설정 → .artifactNotFound → 404.
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.1.0.zip") { res async in
                XCTAssertEqual(res.status, .notFound)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testObjectMissingInStorageReturns404() async throws {
        // 디스크립터는 있으나 스토리지에 객체 없음(데이터 불일치) → 404.
        try await withArchive(store: StubArtifactStore(objects: [:])) { app in
            try await app.test(.GET, "demo/example/1.0.0.zip") { res async in
                XCTAssertEqual(res.status, .notFound)
            }
        }
    }

    func testYankedReleaseReturns410() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.1.zip") { res async in
                XCTAssertEqual(res.status, .gone)
                XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
            }
        }
    }

    func testVersionNotFoundReturns404() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/9.9.9.zip") { res async in
                XCTAssertEqual(res.status, .notFound)
            }
        }
    }

    // MARK: - 보안: 경로 탈출

    /// 저장소에 닿으면 실패하는 스텁. 탈출 입력이 요청→저장소 경계 전에 막히는지 본다.
    struct UnreachableArtifactStore: ArtifactStore {
        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
            XCTFail("storage reached with key \(storageKey)")
            throw ArtifactStoreError.objectNotFound
        }
        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {}
    }

    func testPathTraversalNeverReachesStorage() async throws {
        let paths = [
            "demo/example/..%2F..%2F1.0.0.zip", "demo/example/%2e%2e%2f1.0.0.zip",
            "demo/..%2Fexample/1.0.0.zip", "..%2Fdemo/example/1.0.0.zip",
            "demo/example/1.0.0%2F..%2F..%2Fsecret.zip", "demo/example/1.0.0%00.zip",
            "demo/example%5C..%5C/1.0.0.zip",
        ]
        try await withArchive(store: UnreachableArtifactStore()) { app in
            for path in paths {
                try await app.test(.GET, path) { res async in
                    XCTAssertTrue((400..<500).contains(res.status.code), "\(path) → \(res.status)")
                }
            }
        }
    }

    // MARK: - 보안: storageKey 비유출

    func testStorageKeyNeverLeaks() async throws {
        try await withArchive { app in
            try await app.test(.GET, "demo/example/1.0.0.zip") { res async in
                let headers = res.headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
                XCTAssertFalse(headers.contains(Self.storageKey), "storageKey leaked in headers")
                XCTAssertFalse(res.body.string.contains(Self.storageKey), "storageKey leaked in body")
            }
        }
    }
}

struct SuccessfulTransferLedger: TransferLedger {
    func record(storageKey: String, requester: String, at: Date) async throws {}
}
