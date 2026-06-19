import Logging
import NIOCore
import SotoS3

/// `ArtifactStore`의 운영 구현(S3/MinIO). Soto `getObject`를 **스트리밍**으로 열어 버퍼링 없이 흘려보낸다
/// (Range는 스토리지에 그대로 위임). MinIO는 커스텀 endpoint면 path-style이 자동(s3ForceVirtualHost
/// 미설정)이므로 별도 옵션이 필요 없다. `AWSClient` 수명은 ``Application``이 소유·shutdown한다.
struct S3ArtifactStore: ArtifactStore {
    let s3: S3
    let bucket: String
    let logger: Logger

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
            // 원 Soto 오류(AWS 코드·요청 컨텍스트)를 로깅해 운영자가 배포 문제를 진단할 수 있게 하고,
            // 클라이언트에는 일반 500(storageUnavailable)만 노출한다.
            logger.error("S3 getObject 실패 (bucket=\(bucket) key=\(storageKey)): \(String(reflecting: error))")
            throw ArtifactStoreError.storageUnavailable
        }

        // 응답 본문 길이는 스토리지가 알려준 값(전체 = byteSize, 부분 = range.length)을 신뢰한다 —
        // 라우트가 descriptor 기대치와 대조해 불일치 시 단락한다.
        let byteCount = output.contentLength ?? range?.length ?? 0
        // Soto의 `AWSHTTPBody`(AsyncSequence<ByteBuffer>)를 **직접** 감싼다(펌프 Task/무한 버퍼 없음) —
        // 소비자가 한 청크씩 끌어와 자연 백프레셔를 유지하고, 소비 task 취소가 getObject로 전파된다.
        return ArtifactObject(stream: ArtifactByteStream(output.body), byteCount: byteCount)
    }

    /// `/readyz`용 준비 점검 — headBucket으로 버킷/자격증명/리전 도달성을 확인한다.
    func checkReady() async throws {
        _ = try await s3.headBucket(.init(bucket: bucket))
    }
}
