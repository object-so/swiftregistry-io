import Foundation
import NIOCore

/// 객체 스토리지(S3/MinIO)에서 아티팩트 바이트를 **버퍼링 없이** 스트리밍으로 읽는 추상화.
/// 운영 구현은 Soto 기반 `S3ArtifactStore`(PR5b)이고, 라우트 테스트는 인메모리 스텁을 주입한다
/// (CI에 S3 없음 — `app.artifactStoreFactory`로 주입, `packageQueryFactory`와 동형). `RegistryCore`가
/// Vapor-free여야 하므로 NIO `ByteBuffer` 스트림을 다루는 이 추상화는 RegistryAPI에 둔다.
public protocol ArtifactStore: Sendable {
    /// 객체를 연다. `range`가 nil이면 전체, 있으면 그 바이트 구간만 가져온다(스토리지에 그대로 위임 →
    /// 부분만 스트리밍). 반환 스트림은 청크 단위로 즉시 흘려보낼 수 있어 상수 메모리.
    /// - Throws: 객체 부재/접근 실패 시 ``ArtifactStoreError``.
    func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject

    /// 아티팩트 바이트를 객체 스토리지에 저장한다(발행 경로). 레지스트리는 **콘텐츠 주소** storageKey(키에
    /// SHA-256을 포함)를 쓰므로 같은 키는 항상 같은 바이트를 담는다(다른 콘텐츠 = 다른 키).
    /// 버전 단위 유일성(409)은 DB unique 제약이 강제한다.
    ///
    /// 🔴 **구현은 write-once(조건부 PUT)여야 한다** — 같은 키에 **다른 바이트**를 덮어쓰는 경로가 없어야
    /// 한다. 정책으로 `DeleteObject` 를 막는 것만으로는 불변이 아니다: 같은 키에 다시 `PutObject` 하는 것이
    /// 곧 바꿔치기이고, S3/IAM 에는 "이미 있으면 쓰기 금지"를 표현할 방법이 없다(#318).
    ///
    /// 🔴 **"이미 존재"는 오류가 아니라 멱등 성공이다.** 이전 판의 이 주석은 write-once 가 "콘텐츠 주소 키의
    /// 멱등 재시도를 거부한다"는 이유로 조건부 PUT 을 배제했는데, 그 논거는 **412 를 오류로 전파할 때만**
    /// 참이다. 키가 콘텐츠 주소이므로 `키가 이미 있다 ⟹ 바이트가 같다` 이고, 따라서 조건 실패를 성공으로
    /// 흡수하면 **재시도는 그대로 통과하면서 다른 바이트 덮어쓰기만 막힌다.** 부분 발행(업로드 성공 → DB
    /// 영속 실패) 후 재시도도 계속 가능해야 하므로 이 구분이 필수다.
    ///
    /// 🔴 **단, "이미 있다 ⟹ 같은 바이트"는 이 앱이 그 키를 썼을 때만 참이다.** 자격증명 유출이나
    /// 잘못된 수동 복원으로 다른 바이트가 선점돼 있으면 그대로 흡수해선 안 된다 — 201 을 주면서
    /// 다운로드는 남의 바이트를 서빙하게 된다. 구현은 **흡수 전에 기존 객체가 같은 바이트인지
    /// 확인**하고, 다르면 ``ArtifactStoreError/objectContentMismatch`` 로 발행을 실패시킨다.
    ///
    /// 발행 경로는 **검증을 통과한** 바이트만 넘긴다.
    /// - Throws: 스토리지 실패 시 ``ArtifactStoreError/storageUnavailable``, 같은 키에 다른 바이트가
    ///   있으면 ``ArtifactStoreError/objectContentMismatch``. 조건 실패(412) 자체는 기존 바이트가
    ///   동일할 때 **throw 하지 않는다**(위 참고).
    func put(storageKey: String, bytes: [UInt8], contentType: String) async throws

    /// 스토리지 준비 상태 점검(`/readyz`). 자격증명·엔드포인트·리전이 잘못됐으면 throw 한다. 기본 구현은
    /// no-op(인메모리 스텁); 운영 S3 구현이 object-level 점검(headObject)을 한다.
    /// Only temporary publish-job objects may be deleted through this API.
    func deleteStaging(storageKey: String) async throws

    func checkReady() async throws

    func signedDownloadURL(storageKey: String, expectedByteCount: Int64, expiresIn: TimeInterval, transferReference: UUID?) async throws -> URL
}

public extension ArtifactStore {
    func deleteStaging(storageKey: String) async throws { throw ArtifactStoreError.storageUnavailable }
    func checkReady() async throws {}
    func signedDownloadURL(storageKey: String, expectedByteCount: Int64, expiresIn: TimeInterval) async throws -> URL {
        try await signedDownloadURL(storageKey: storageKey, expectedByteCount: expectedByteCount, expiresIn: expiresIn, transferReference: nil)
    }

    func signedDownloadURL(storageKey: String, expectedByteCount: Int64, expiresIn: TimeInterval, transferReference: UUID?) async throws -> URL {
        throw ArtifactStoreError.storageUnavailable
    }
}

/// 닫힌 바이트 구간(inclusive). HTTP `Range: bytes=start-end`와 1:1 — S3 `Range: bytes=start-end`로 전달.
public struct ByteRange: Sendable, Equatable {
    public let start: Int64
    public let end: Int64   // inclusive

    public init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }

    /// S3 GetObject `Range` 헤더용 문자열.
    public var httpValue: String { "bytes=\(start)-\(end)" }
    /// 반환 바이트 수(Content-Length on 206).
    public var length: Int64 { end - start + 1 }
}

/// 열린 객체: 바이트 스트림 + 알려진 길이. `byteCount`는 이 응답(전체 또는 부분)의 길이로,
/// Content-Length 설정에 쓰인다(스트림을 collect 하지 않는다).
public struct ArtifactObject: Sendable {
    /// 스트리밍 본문(청크별 ByteBuffer). 단일 소비 — 한 번만 순회한다.
    public let stream: ArtifactByteStream
    /// 이 응답 본문의 바이트 수(전체 = byteSize, 부분 = range.length).
    public let byteCount: Int64

    public init(stream: ArtifactByteStream, byteCount: Int64) {
        self.stream = stream
        self.byteCount = byteCount
    }
}

/// 임의의 `AsyncSequence<ByteBuffer>`를 감싼 타입 소거 바이트 스트림. 소비자(Vapor writer)가 한
/// 청크씩 **직접** 끌어오므로(중간 무한 버퍼 없음) 느린 클라이언트에도 상수 메모리/자연 백프레셔가
/// 유지된다. 소비 task 취소가 base 반복으로 전파되어 업스트림(Soto getObject)도 멈춘다.
public struct ArtifactByteStream: AsyncSequence, Sendable {
    public typealias Element = ByteBuffer
    private let makeIterator: @Sendable () -> AsyncIterator

    /// base 시퀀스(예: Soto `AWSHTTPBody`)를 그대로 감싼다 — 버퍼링/펌프 Task 없이 직접 순회.
    public init<Base: AsyncSequence & Sendable>(_ base: Base) where Base.Element == ByteBuffer {
        self.makeIterator = { AsyncIterator(base.makeAsyncIterator()) }
    }

    /// 고정 버퍼들로부터(스텁/시드용) 구성한다.
    public init(buffers: [ByteBuffer]) {
        self.init(AsyncStream<ByteBuffer> { continuation in
            for buffer in buffers { continuation.yield(buffer) }
            continuation.finish()
        })
    }

    public func makeAsyncIterator() -> AsyncIterator { makeIterator() }

    /// base 이터레이터를 타입 소거한 이터레이터(closure로 `next`를 boxing). 단일 task 내에서만 순회한다.
    public struct AsyncIterator: AsyncIteratorProtocol {
        private let _next: () async throws -> ByteBuffer?

        init<Base: AsyncIteratorProtocol>(_ base: Base) where Base.Element == ByteBuffer {
            var iterator = base
            self._next = { try await iterator.next() }
        }

        public mutating func next() async throws -> ByteBuffer? { try await _next() }
    }
}

/// 스토리지 접근 실패. 라우트는 `.objectNotFound`를 404(`RegistryReadError.artifactNotFound` 동등)로,
/// 그 외는 500으로 매핑한다(스토리지 내부 오류를 클라이언트에 노출하지 않음).
public enum ArtifactStoreError: Error, Sendable, Equatable {
    /// 객체가 스토리지에 없음(storageKey는 있으나 오브젝트 부재 — 데이터 불일치).
    case objectNotFound
    /// 스토리지가 응답하지 않음/구성 오류 등(메시지는 로깅용 — 클라이언트 비노출).
    case storageUnavailable
    /// 같은 키에 **다른 바이트**가 이미 있다. 콘텐츠 주소 키이므로 정상 경로에서는 일어날 수 없고,
    /// 자격증명 유출·잘못된 수동 복원 등으로 선점된 경우다. 발행을 **실패시켜야** 한다 —
    /// 그대로 두면 201 을 주면서 다운로드는 남의 바이트를 서빙한다(#318 리뷰).
    case objectContentMismatch
}

/// Cannot overlap a published archive's scope/name/version key, even for scope publish-staging.
enum PublishStagingKey {
    static func isValid(_ key: String) -> Bool {
        let components = key.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2, components[0] == "publish-staging", components[1].hasSuffix(".zip"),
              let id = UUID(uuidString: String(components[1].dropLast(4))) else { return false }
        return key == "publish-staging/\(id.uuidString.lowercased()).zip"
    }
}
