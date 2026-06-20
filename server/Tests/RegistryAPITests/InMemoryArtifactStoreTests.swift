import XCTVapor
import NIOCore
@testable import RegistryAPI

/// ``InMemoryArtifactStore`` 테스트 하네스 자체의 계약 검증(put 기록·read-back·실패·멱등). 발행 라우트
/// 테스트(PR4c)가 이 스토어로 DB/S3 없이 put 부수효과를 검증하므로, 스토어의 정확성을 먼저 못 박는다.
final class InMemoryArtifactStoreTests: XCTestCase {
    func testPutThenOpenReturnsBytes() async throws {
        let store = InMemoryArtifactStore()
        let bytes: [UInt8] = [1, 2, 3, 4, 5]
        try await store.put(storageKey: "k", bytes: bytes, contentType: "application/zip")

        let object = try await store.open(storageKey: "k", range: nil)
        var collected: [UInt8] = []
        for try await chunk in object.stream { collected.append(contentsOf: chunk.readableBytesView) }
        XCTAssertEqual(collected, bytes)
        XCTAssertEqual(object.byteCount, 5)
        let putCount = await store.putCount
        XCTAssertEqual(putCount, 1)
    }

    func testOpenMissingThrowsObjectNotFound() async throws {
        let store = InMemoryArtifactStore()
        await XCTAssertThrowsErrorAsync(try await store.open(storageKey: "missing", range: nil)) { error in
            XCTAssertEqual(error as? ArtifactStoreError, .objectNotFound)
        }
    }

    func testFailPutThrowsStorageUnavailable() async throws {
        let store = InMemoryArtifactStore(failPut: true)
        await XCTAssertThrowsErrorAsync(try await store.put(storageKey: "k", bytes: [1], contentType: "application/zip")) { error in
            XCTAssertEqual(error as? ArtifactStoreError, .storageUnavailable)
        }
        let stored = await store.stored("k")
        XCTAssertNil(stored)
    }

    func testContentAddressedReputIsIdempotent() async throws {
        // 같은 (콘텐츠 주소) 키 재put = 멱등 재시도: 같은 바이트라 무해, 되읽기도 동일.
        let store = InMemoryArtifactStore()
        try await store.put(storageKey: "k", bytes: [9, 9], contentType: "application/zip")
        try await store.put(storageKey: "k", bytes: [9, 9], contentType: "application/zip")
        let stored = await store.stored("k")
        let putCount = await store.putCount
        XCTAssertEqual(stored, [9, 9])
        XCTAssertEqual(putCount, 2)
    }
}

/// async throws 단언 헬퍼(XCTest는 동기 XCTAssertThrowsError만 제공).
func XCTAssertThrowsErrorAsync<T>(
    _ expression: @autoclosure () async throws -> T,
    _ errorHandler: (Error) -> Void = { _ in },
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("Expected error but none thrown", file: file, line: line)
    } catch {
        errorHandler(error)
    }
}
