import Foundation
import Logging
import NIOCore
import NIOHTTP1
import SotoCore
import SotoS3

/// `ArtifactStore`의 운영 구현(S3/MinIO). Soto `getObject`를 **스트리밍**으로 열어 버퍼링 없이 흘려보낸다
/// (Range는 스토리지에 그대로 위임). MinIO는 커스텀 endpoint면 path-style이 자동(s3ForceVirtualHost
/// 미설정)이므로 별도 옵션이 필요 없다. `AWSClient` 수명은 ``Application``이 소유·shutdown한다.
///
/// **IAM 요구사항**: 런타임 역할은 아티팩트 버킷에 `s3:GetObject`(read), `s3:PutObject`(발행 write), **그리고
/// `s3:ListBucket`** 이 필요하다. ListBucket이 있어야 **부재 객체가 403이 아니라 404(NoSuchKey)** 로 와서
/// "객체 부재(404)"와 "자격증명/정책 오류(403)"를 구분할 수 있다(ListBucket 없으면 S3는 부재 키에도
/// 존재은닉용 403을 반환). 이 구분은 `open`(404→artifactNotFound, 그 외→500)과 `checkReady`(404→ready,
/// 403→down) 모두의 정확성에 필요하다. **PutObject가 누락되면** `put`(발행)이 AccessDenied →
/// storageUnavailable(500)로 실패하지만, `/readyz`는 GetObject만 검증하므로 green으로 남는다 — S3는
/// 비파괴적 PutObject 권한 점검을 제공하지 않아(probe 객체를 실제로 써야 함) readyz가 write 권한을 확인할
/// 수 없으므로, 프로비저닝에서 PutObject를 반드시 부여해야 한다.
struct S3ArtifactStore: ArtifactStore {
    let s3: S3
    let bucket: String
    let logger: Logger
    var downloadEndpoint: String? = nil
    var readinessS3: S3?

    /// Staging keys are random, single-owner objects. Delete versions explicitly: an unversioned DELETE
    /// on a versioned bucket only adds a marker and would retain the upload bytes indefinitely.
    /// Runtime IAM needs ListBucketVersions and DeleteObjectVersion for publish-staging/* only.
    func deleteStaging(storageKey: String) async throws {
        guard PublishStagingKey.isValid(storageKey) else {
            throw ArtifactStoreError.storageUnavailable
        }
        do {
            var keyMarker: String?, versionMarker: String?
            repeat {
                let page = try await s3.listObjectVersions(.init(bucket: bucket, keyMarker: keyMarker,
                    prefix: storageKey, versionIdMarker: versionMarker))
                for version in page.versions ?? [] where version.key == storageKey {
                    guard let id = version.versionId, !id.isEmpty else { throw ArtifactStoreError.storageUnavailable }
                    _ = try await s3.deleteObject(.init(bucket: bucket, key: storageKey, versionId: id))
                }
                for marker in page.deleteMarkers ?? [] where marker.key == storageKey {
                    guard let id = marker.versionId, !id.isEmpty else { throw ArtifactStoreError.storageUnavailable }
                    _ = try await s3.deleteObject(.init(bucket: bucket, key: storageKey, versionId: id))
                }
                guard page.isTruncated == true else { break }
                guard let next = page.nextKeyMarker,
                      next != keyMarker || page.nextVersionIdMarker != versionMarker else { throw ArtifactStoreError.storageUnavailable }
                keyMarker = next; versionMarker = page.nextVersionIdMarker
            } while true
        } catch { throw ArtifactStoreError.storageUnavailable }
    }

    func signedDownloadURL(storageKey: String, expectedByteCount: Int64, expiresIn: TimeInterval, transferReference: UUID?) async throws -> URL {
        guard expectedByteCount >= 0 else { throw ArtifactStoreError.storageUnavailable }
        let head: S3.HeadObjectOutput
        do { head = try await s3.headObject(.init(bucket: bucket, key: storageKey)) }
        catch {
            if Self.isObjectAbsent(error) {
                // Bodyless HEAD 404도 버킷 부재일 수 있으므로 객체 부재로 숨기지 않는다.
                do { _ = try await s3.headBucket(.init(bucket: bucket)) }
                catch { throw ArtifactStoreError.storageUnavailable }
                throw ArtifactStoreError.objectNotFound
            }
            throw ArtifactStoreError.storageUnavailable
        }
        guard head.contentLength == expectedByteCount else { throw ArtifactStoreError.objectContentMismatch }
        return try await generateSignedDownloadURL(storageKey: storageKey, expiresIn: expiresIn, transferReference: transferReference)
    }

    func generateSignedDownloadURL(storageKey: String, expiresIn: TimeInterval, transferReference: UUID? = nil, signingService: S3? = nil) async throws -> URL {
        guard expiresIn.isFinite, expiresIn >= 1, expiresIn <= 60,
              !bucket.isEmpty, !bucket.contains("/"),
              !storageKey.isEmpty, storageKey.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              var components = URLComponents(string: downloadEndpoint ?? s3.endpoint), components.scheme == "https",
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil, components.path.isEmpty || components.path == "/" else { throw ArtifactStoreError.storageUnavailable }
        if s3.config.options.contains(.s3ForceVirtualHost) {
            components.host = bucket + "." + host
            components.path = "/" + storageKey
        } else {
            components.path = "/" + bucket + "/" + storageKey
        }
        var query = [URLQueryItem(name: "response-cache-control", value: "private, no-store")]
        if let transferReference {
            query.append(URLQueryItem(name: "sr-transfer-id", value: transferReference.uuidString.lowercased()))
        }
        components.queryItems = query
        guard let url = components.url else { throw ArtifactStoreError.storageUnavailable }
        return try await (signingService ?? s3).signURL(url: url, httpMethod: .GET, expires: .seconds(Int64(expiresIn)))
    }

    func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
        let request = S3.GetObjectRequest(bucket: bucket, key: storageKey, range: range?.httpValue)
        let output: S3.GetObjectOutput
        do {
            output = try await s3.getObject(request)
        } catch let error as S3ErrorType where error == .noSuchKey {
            // **키 부재만** 404(artifactNotFound). 역할에 `s3:ListBucket`이 있어야 부재 객체가 403이 아니라
            // NoSuchKey(404)로 와서 여기에 잡힌다(타입 doc의 IAM 요구사항 참고). NoSuchBucket·접근 거부(403)
            // 등은 설정/스토리지 장애이므로 storageUnavailable → 500(아티팩트 부재로 위장하지 않아 감지 가능).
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

    /// 아티팩트 바이트를 **조건부**로 저장한다(write-once). `If-None-Match: *` 로 **키가 없을 때만** 쓴다 —
    /// 같은 키에 다른 바이트를 덮어쓰는 경로를 스토리지 수준에서 없앤다(#318, 타입 doc 참고).
    ///
    /// 🔴 **조건 실패(412)는 성공으로 흡수한다.** 키가 콘텐츠 주소이므로 `이미 있다 ⟹ 바이트가 같다` 이고,
    /// 오류로 올리면 부분 발행(업로드 성공 → DB 영속 실패) 후 재시도가 **영구히 막힌다.**
    /// Soto 오류는 로깅하고 클라이언트에는 일반 storageUnavailable(500)만 노출한다(원 오류·요청 컨텍스트 비노출).
    func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {
        let request = S3.PutObjectRequest(
            body: .init(buffer: ByteBuffer(bytes: bytes)),
            bucket: bucket,
            contentType: contentType,
            ifNoneMatch: "*",
            key: storageKey
        )
        // 🔴 **409 ConditionalRequestConflict 는 재시도해야 한다.** 조건부 쓰기가 겹치면 S3 는 412 가
        // 아니라 이 코드를 주고 재시도를 요구한다. 재시도하면 성공하거나 412 가 되어 아래 기존 객체
        // 검증 경로로 간다. 재시도하지 않으면 **같은 아카이브의 동시 발행이 500 으로 떨어진다.**
        var attempt = 0
        while true {
            attempt += 1
            do {
                _ = try await s3.putObject(request)
                return
            } catch where Self.isConditionalConflict(error) && attempt < Self.maxConditionalPutAttempts {
                logger.notice("S3 putObject 조건부 쓰기 충돌 — 재시도 \(attempt)/\(Self.maxConditionalPutAttempts) (key=\(storageKey))")
                try await Task.sleep(nanoseconds: UInt64(attempt) * 50_000_000)
                continue
            } catch where Self.isPreconditionFailed(error) {
                // 🔴 **흡수하기 전에 정말 같은 바이트인지 확인한다.** "이미 있다 ⟹ 같은 바이트"는
                // 이 앱이 그 키를 썼을 때만 참이고, 선점된 객체(자격증명 유출·잘못된 수동 복원)를
                // 그대로 성공 처리하면 201 을 주면서 다운로드는 남의 바이트를 서빙한다(#318 리뷰).
                try await verifyExistingMatches(storageKey: storageKey, expected: bytes)
                logger.notice("S3 putObject 조건 실패 — 같은 바이트가 이미 있어 멱등 처리 (key=\(storageKey))")
                return
            } catch {
                logger.error("S3 putObject 실패 (bucket=\(bucket) key=\(storageKey)): \(String(reflecting: error))")
                throw ArtifactStoreError.storageUnavailable
            }
        }
    }

    /// 조건부 PUT 충돌 재시도 횟수(첫 시도 포함). 겹침은 드물고 짧게 끝나므로 작게 잡는다 —
    /// 소진하면 일반 실패(500)로 떨어져 발행자가 다시 시도한다.
    static let maxConditionalPutAttempts = 3

    /// Soto 오류에서 **판정에 필요한 두 값**만 뽑는다. Soto 의 오류 타입은 이니셜라이저가 internal
    /// 이라 테스트에서 만들 수 없으므로, 판정 규칙은 아래처럼 값만 받는 함수로 분리해 고정한다.
    static func errorSignature(_ error: any Error) -> (code: String, status: HTTPResponseStatus?) {
        if let s3 = error as? S3ErrorType { return (s3.errorCode, nil) }
        if let raw = error as? AWSRawError { return (raw.context.message, raw.context.responseCode) }
        if let response = error as? AWSResponseError { return (response.errorCode, response.context?.responseCode) }
        return ("", nil)
    }

    /// 조건부 PUT 의 사전조건 실패(412). 타입화된 코드와 raw 상태 코드 **양쪽**을 본다 —
    /// S3 호환 구현(MinIO 등)이 타입화된 코드를 주지 않을 수 있기 때문이다.
    static func isPreconditionFailed(code: String, status: HTTPResponseStatus?) -> Bool {
        code == "PreconditionFailed" || status == .preconditionFailed
    }
    static func isPreconditionFailed(_ error: any Error) -> Bool {
        let s = errorSignature(error)
        return isPreconditionFailed(code: s.code, status: s.status)
    }

    /// 조건부 쓰기 충돌(409 `ConditionalRequestConflict`) — S3 는 재시도를 요구한다.
    ///
    /// 🔴 **bare 409 로 매칭하지 않는다.** 409 에는 `OperationAborted` 등 다른 의미도 있어서,
    /// 그것까지 재시도로 삼키면 무관한 충돌을 되풀이한다. **코드 문자열**로 좁힌다.
    static func isConditionalConflict(code: String, status: HTTPResponseStatus?) -> Bool {
        code.contains("ConditionalRequestConflict")
    }
    static func isConditionalConflict(_ error: any Error) -> Bool {
        let s = errorSignature(error)
        return isConditionalConflict(code: s.code, status: s.status)
    }

    /// 412 흡수 전 확인 — 이미 있는 객체가 **넘어온 바이트와 정확히 같은지** 스트리밍 비교한다.
    ///
    /// 길이를 먼저 보고 다르면 본문을 끝까지 읽지 않는다. 이 경로는 재시도/선점에서만 타므로
    /// 정상 발행의 비용에 영향이 없다.
    private func verifyExistingMatches(storageKey: String, expected: [UInt8]) async throws {
        let existing: ArtifactObject
        do {
            existing = try await open(storageKey: storageKey, range: nil)
        } catch {
            // 412 를 받았는데 읽을 수 없다 = 판정 불가. 흡수하지 않는다(fail closed).
            logger.error("조건 실패 후 기존 객체 확인 불가 (key=\(storageKey)): \(String(reflecting: error))")
            throw ArtifactStoreError.storageUnavailable
        }
        guard existing.byteCount == Int64(expected.count) else {
            logger.error("같은 키에 다른 크기의 객체가 있다 (key=\(storageKey) 기존=\(existing.byteCount) 신규=\(expected.count))")
            throw ArtifactStoreError.objectContentMismatch
        }
        var index = 0
        for try await buffer in existing.stream {
            for byte in buffer.readableBytesView {
                guard index < expected.count, byte == expected[index] else {
                    logger.error("같은 키에 다른 바이트의 객체가 있다 (key=\(storageKey) offset=\(index))")
                    throw ArtifactStoreError.objectContentMismatch
                }
                index += 1
            }
        }
        guard index == expected.count else {
            logger.error("기존 객체가 선언된 길이보다 짧다 (key=\(storageKey) 읽음=\(index) 기대=\(expected.count))")
            throw ArtifactStoreError.objectContentMismatch
        }
    }


    /// readyz 준비 점검용 probe key(항상 부재 기대). object-level HEAD라 bucket-level `headBucket`보다 적은
    /// 권한으로 충분하다(GetObject+ListBucket이면 부재 키가 404로 와서 도달성·자격증명을 검증).
    static let readinessProbeKey = ".readyz-probe"
    static let readinessTimeout: TimeAmount = .seconds(2)

    /// `/readyz`용 준비 점검 — **object-level** `headObject`(부재 probe key)로 S3 자격증명/엔드포인트/리전/
    /// 권한을 검증한다(`headBucket`을 피해 bucket-level만 요구하지 않음). 역할에 `s3:GetObject`+`s3:ListBucket`이
    /// 있으면 부재 키는 **404**(NoSuchKey/NotFound) → **ready**. 그 외는 모두 **down**으로 전파한다 — 특히
    /// **403(자격증명/정책 오류)**: 잘못된 키/시크릿이나 아티팩트 접근 불가 역할은 403을 반환하는데, 이를
    /// ready로 처리하면 readyz가 통과하고도 모든 다운로드가 storageUnavailable로 실패하므로 down이어야 한다
    /// (헬스 점검의 목적이 바로 이 설정 오류를 잡는 것). 연결/DNS/TLS/5xx/NoSuchBucket도 down.
    func checkReady() async throws {
        let probe = readinessS3 ?? s3.with(timeout: Self.readinessTimeout)
        do {
            _ = try await probe.headObject(.init(bucket: bucket, key: Self.readinessProbeKey))
        } catch {
            // 부재 객체(404)만 ready. 403·기타는 실제 설정/스토리지 문제 → 전파 → down.
            guard Self.isObjectAbsent(error) else { throw error }
        }
        if downloadEndpoint != nil {
            // 내부 HEAD 성공만으로 외부 DNS/TLS·서명 프록시 경로의 준비 상태를 보장할 수 없다.
            do {
                let url = try await generateSignedDownloadURL(storageKey: Self.readinessProbeKey, expiresIn: 60, signingService: probe)
                let response = try await probe.client.httpClient.execute(
                    request: .init(url: url, method: .GET, headers: [:], body: .init()),
                    timeout: Self.readinessTimeout, logger: logger
                )
                let body = try await response.body.collect(upTo: 4096)
                guard response.status == .notFound, body.readableBytes <= 4096,
                      body.getString(at: body.readerIndex, length: body.readableBytes)?.contains("<Code>NoSuchKey</Code>") == true
                else { throw ArtifactStoreError.storageUnavailable }
            } catch {
                // capability URL이 포함된 HTTP 오류를 readiness 로그로 전달하지 않는다.
                throw ArtifactStoreError.storageUnavailable
            }
        }
    }

    /// 오류가 **객체 부재(404)** 응답인지 판정한다(ListBucket 보유 시 부재 키는 404). 자격증명/정책 오류(403)와
    /// 명확히 구분된다. bodyless HEAD는 SotoS3가 코드를 합성하지 못해 404가 `AWSRawError`로 올 수 있으므로
    /// 타입화된 `S3ErrorType`(notFound/noSuchKey)과 `AWSRawError`(responseCode 404) **양쪽**을 본다.
    static func isObjectAbsent(_ error: Error) -> Bool {
        if let s3 = error as? S3ErrorType, s3 == .notFound || s3 == .noSuchKey {
            return true
        }
        if let raw = error as? AWSRawError, raw.context.responseCode == .notFound {
            return true
        }
        return false
    }
}
