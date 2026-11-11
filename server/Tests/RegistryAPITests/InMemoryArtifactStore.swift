import NIOCore
@testable import RegistryAPI

/// 발행 경로 라우트 테스트용 인메모리 ``ArtifactStore``(CI엔 S3 없음 — `app.artifactStoreFactory`로 주입).
/// put을 기록하고 open으로 되읽으며, 실패 주입을 지원한다. 참조 의미(actor)라 put → read-back을 검증할 수 있다.
actor InMemoryArtifactStore: ArtifactStore {
    private(set) var objects: [String: [UInt8]]
    private(set) var putCount = 0
    private(set) var openCount = 0
    private let failPut: Bool

    init(objects: [String: [UInt8]] = [:], failPut: Bool = false) {
        self.objects = objects
        self.failPut = failPut
    }

    func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {
        if failPut { throw ArtifactStoreError.storageUnavailable }
        putCount += 1
        objects[storageKey] = bytes
    }

    func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
        openCount += 1
        guard let full = objects[storageKey] else { throw ArtifactStoreError.objectNotFound }
        let slice: [UInt8]
        if let range {
            slice = Array(full[Int(range.start)...Swift.min(Int(range.end), full.count - 1)])
        } else {
            slice = full
        }
        return ArtifactObject(stream: ArtifactByteStream(buffers: [ByteBuffer(bytes: slice)]), byteCount: Int64(slice.count))
    }

    func deleteStaging(storageKey: String) async throws {
        guard PublishStagingKey.isValid(storageKey) else { throw ArtifactStoreError.storageUnavailable }
        objects.removeValue(forKey: storageKey)
    }

    func stored(_ key: String) -> [UInt8]? { objects[key] }
}
