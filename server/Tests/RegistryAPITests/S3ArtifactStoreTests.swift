import XCTest
import Logging
import NIOCore
import SotoCore
import SotoS3
@testable import RegistryAPI

/// `S3ArtifactStore`의 **MinIO/S3 통합** 테스트. CI엔 S3가 없으므로 `S3_ENDPOINT`(또는 자격증명)가
/// 없으면 `XCTSkip`한다. 로컬에서 `docker compose up -d minio minio-init` 후 S3_* env로 실행한다
/// (예: `S3_ENDPOINT=http://127.0.0.1:9000 S3_ACCESS_KEY_ID=minioadmin … swift test`).
final class S3ArtifactStoreTests: XCTestCase {
    private struct Config {
        let endpoint: String, accessKey: String, secretKey: String, bucket: String, region: String
    }

    private func loadConfig() throws -> Config {
        // **명시 opt-in** — `.env.example`이 S3_*를 정의하므로 direnv만 로드하고 MinIO 미기동 시 네트워크
        // 실패가 나지 않도록, 별도 플래그가 있을 때만 통합 테스트를 실행한다(평소 server 테스트는 skip).
        guard ProcessInfo.processInfo.environment["RUN_S3_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_S3_INTEGRATION_TESTS != 1 — MinIO 통합 테스트 건너뜀.")
        }
        guard let endpoint = ProcessInfo.processInfo.environment["S3_ENDPOINT"], !endpoint.isEmpty,
              let accessKey = ProcessInfo.processInfo.environment["S3_ACCESS_KEY_ID"], !accessKey.isEmpty,
              let secretKey = ProcessInfo.processInfo.environment["S3_SECRET_ACCESS_KEY"], !secretKey.isEmpty,
              let bucket = ProcessInfo.processInfo.environment["S3_BUCKET_ARTIFACTS"], !bucket.isEmpty else {
            throw XCTSkip("S3_* env 미설정 — MinIO 통합 테스트 건너뜀(CI엔 S3 없음).")
        }
        return Config(endpoint: endpoint, accessKey: accessKey, secretKey: secretKey, bucket: bucket,
                      region: ProcessInfo.processInfo.environment["S3_REGION"] ?? "us-east-1")
    }

    private func collect(_ object: ArtifactObject) async throws -> [UInt8] {
        var bytes: [UInt8] = []
        for try await buffer in object.stream { bytes.append(contentsOf: buffer.readableBytesView) }
        return bytes
    }

    func testPutAndStreamRoundtrip() async throws {
        let config = try loadConfig()
        let client = AWSClient(credentialProvider: .static(accessKeyId: config.accessKey, secretAccessKey: config.secretKey))
        do {
            try await runRoundtrip(client: client, config: config)
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()   // AWSClient는 deinit 전 반드시 shutdown.
    }

    private func runRoundtrip(client: AWSClient, config: Config) async throws {
        let s3 = S3(client: client, region: Region(rawValue: config.region), endpoint: config.endpoint)

        // 버킷 보장(이미 있으면 무시).
        do { _ = try await s3.createBucket(.init(bucket: config.bucket)) } catch { /* 이미 존재 */ }

        let key = "test/s3-artifact-store-roundtrip.bin"
        let payload = (0..<200).flatMap { _ in [UInt8](repeating: UInt8(ascii: "Z"), count: 16) }   // 3200 bytes

        let store = S3ArtifactStore(s3: s3, bucket: config.bucket, logger: Logger(label: "test.s3"))
        // 실 S3 put 경로(발행 저장)를 행사한다 — 이후 open으로 되읽어 라운드트립을 검증한다.
        try await store.put(storageKey: key, bytes: payload, contentType: "application/zip")

        // 전체 다운로드.
        let full = try await store.open(storageKey: key, range: nil)
        XCTAssertEqual(full.byteCount, Int64(payload.count))
        let fullBytes = try await collect(full)
        XCTAssertEqual(fullBytes, payload)

        // 부분(Range) 다운로드.
        let partial = try await store.open(storageKey: key, range: ByteRange(start: 0, end: 99))
        XCTAssertEqual(partial.byteCount, 100)
        let partialBytes = try await collect(partial)
        XCTAssertEqual(partialBytes, Array(payload[0...99]))

        // 존재하지 않는 키 → objectNotFound.
        do {
            _ = try await store.open(storageKey: "test/does-not-exist.bin", range: nil)
            XCTFail("missing key should throw")
        } catch ArtifactStoreError.objectNotFound {
            // expected
        }
    }
    /// #318 — 조건부 PUT(write-once)이 **다른 바이트 덮어쓰기를 막고**, 같은 키 재업로드는
    /// **멱등 성공**으로 흡수하는지 실제 MinIO 로 확인한다.
    ///
    /// 둘을 한 테스트에서 보는 이유: 하나만 보면 반대쪽이 깨져도 통과한다. 덮어쓰기만 보면
    /// "전부 거부"로도 통과하고(부분 발행 복구 불가), 멱등만 보면 "조건 없음"으로도 통과한다.
    func testConditionalPutIsWriteOnceButIdempotent() async throws {
        let config = try loadConfig()
        let client = AWSClient(credentialProvider: .static(accessKeyId: config.accessKey, secretAccessKey: config.secretKey))
        do {
            try await runConditionalPut(client: client, config: config)
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()
    }

    private func runConditionalPut(client: AWSClient, config: Config) async throws {
        let s3 = S3(client: client, region: Region(rawValue: config.region), endpoint: config.endpoint)
        do { _ = try await s3.createBucket(.init(bucket: config.bucket)) } catch { /* 이미 존재 */ }

        let store = S3ArtifactStore(s3: s3, bucket: config.bucket, logger: Logger(label: "test.s3"))
        let key = "test/cond-put-\(UUID().uuidString).bin"
        let original: [UInt8] = Array("original-bytes".utf8)
        let different: [UInt8] = Array("DIFFERENT-BYTES".utf8)

        // 1) 최초 저장
        try await store.put(storageKey: key, bytes: original, contentType: "application/octet-stream")
        var stored = try await collect(store.open(storageKey: key, range: nil))
        XCTAssertEqual(stored, original)

        // 2) 같은 키 재업로드 → **throw 하지 않는다**(멱등 성공). 부분 발행 재시도가 계속 가능해야 한다.
        try await store.put(storageKey: key, bytes: original, contentType: "application/octet-stream")

        // 3) 🔴 다른 바이트로 덮어쓰기 시도. 판정은 "throw 여부"가 아니라 **저장된 바이트**로 한다 —
        //    조건부 PUT 이 빠져도 throw 는 안 나므로, throw 로 보면 결함을 놓친다.
        try await store.put(storageKey: key, bytes: different, contentType: "application/octet-stream")
        stored = try await collect(store.open(storageKey: key, range: nil))
        XCTAssertEqual(stored, original, "조건부 PUT 이 빠지면 여기서 DIFFERENT-BYTES 가 나온다")
    }

}
