import Logging
import NIOCore
import NIOHTTP1
import SotoCore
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

    /// readyz 준비 점검용 probe key(항상 부재 기대). object-level HEAD라 `s3:ListBucket` 불요.
    static let readinessProbeKey = ".readyz-probe"

    /// `/readyz`용 준비 점검 — **object-level** `headObject`(probe key)로 스토리지 **도달성**을 확인한다
    /// (headBucket은 bucket-level `s3:ListBucket`을 요구해 최소권한 IAM에서 403). 자격증명/엔드포인트/리전
    /// 해석이 끝나고 S3가 HTTP로 응답하면(404 객체 부재 **또는 403 권한 거부**) ready로 본다 — 403을 ready로
    /// 처리하는 이유: 최소권한 정책(예: 특정 prefix에만 `s3:GetObject`, `s3:ListBucket` 없음)에서 부재 probe
    /// key HEAD는 404가 아니라 403을 반환하는데, 이는 스토리지 health가 아니라 **객체 권한 범위**의 문제이며
    /// 실제 read 실패는 다운로드 시점에 표면화된다. 연결/DNS/TLS/5xx/NoSuchBucket 등 **응답 없음·서버 장애**만
    /// throw → readyz down.
    func checkReady() async throws {
        do {
            _ = try await s3.headObject(.init(bucket: bucket, key: Self.readinessProbeKey))
        } catch {
            // S3가 HTTP로 응답한 도달성 신호(403/404)면 ready, 그 외(진짜 장애)는 그대로 전파 → down.
            guard Self.isReachableResponse(error) else { throw error }
        }
    }

    /// readyz에서 잡은 오류가 "스토리지 도달 가능"(S3가 HTTP로 응답)을 의미하는지 판정한다. 404(객체 부재)·
    /// 403(권한 범위 밖)은 도달 가능 → ready. bodyless HEAD 응답은 SotoS3가 코드를 합성하지 못해 404만
    /// `S3ErrorType.notFound`로 올라오고 403은 `AWSRawError`로 오므로 **두 타입 모두** 처리한다.
    static func isReachableResponse(_ error: Error) -> Bool {
        // 타입화된 S3 오류: 객체 부재(404)·권한 거부(403)는 S3가 응답한 것.
        if let s3 = error as? S3ErrorType, s3 == .notFound || s3 == .noSuchKey || s3 == .accessDenied {
            return true
        }
        // bodyless HEAD는 code 합성이 안 돼 AWSRawError로 옴 — HTTP 상태로 판정(403/404 → 도달 가능).
        if let raw = error as? AWSRawError, raw.context.responseCode == .notFound || raw.context.responseCode == .forbidden {
            return true
        }
        return false
    }
}
