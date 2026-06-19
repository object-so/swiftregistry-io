import NIOCore
import SotoS3

/// `ArtifactStore`의 운영 구현(S3/MinIO). Soto `getObject`를 **스트리밍**으로 열어 버퍼링 없이 흘려보낸다
/// (Range는 스토리지에 그대로 위임). MinIO는 커스텀 endpoint면 path-style이 자동(s3ForceVirtualHost
/// 미설정)이므로 별도 옵션이 필요 없다. `AWSClient` 수명은 ``Application``이 소유·shutdown한다.
struct S3ArtifactStore: ArtifactStore {
    let s3: S3
    let bucket: String

    func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
        let request = S3.GetObjectRequest(bucket: bucket, key: storageKey, range: range?.httpValue)
        let output: S3.GetObjectOutput
        do {
            output = try await s3.getObject(request)
        } catch let error as S3ErrorType where error == .noSuchKey {
            // **키 부재만** 404(artifactNotFound). NoSuchBucket·접근 거부 등은 설정/스토리지 장애이므로
            // storageUnavailable → 500(아티팩트 부재로 위장하지 않아 운영자가 배포 문제를 감지).
            throw ArtifactStoreError.objectNotFound
        } catch {
            throw ArtifactStoreError.storageUnavailable
        }

        // 응답 본문 길이는 스토리지가 알려준 값(전체 = byteSize, 부분 = range.length)을 신뢰한다 —
        // 라우트가 descriptor 기대치와 대조해 불일치 시 단락한다.
        let byteCount = output.contentLength ?? range?.length ?? 0
        // Soto의 `AWSHTTPBody`(AsyncSequence<ByteBuffer>)를 타입 소거 스트림으로 브리지한다.
        // 구독 종료(클라이언트 중단)는 onTermination → 펌프 Task 취소 → 업스트림 getObject 취소로 전파.
        let body = output.body
        let stream = ArtifactByteStream {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await buffer in body { continuation.yield(buffer) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        return ArtifactObject(stream: stream, byteCount: byteCount)
    }
}
