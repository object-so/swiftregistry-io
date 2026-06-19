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

/// `AsyncThrowingStream<ByteBuffer, Error>`를 감싼 타입 소거 바이트 스트림.
/// (Soto의 구체 body 타입을 라우트/스텁에서 숨기고, 스텁이 손쉽게 구성하도록.)
public struct ArtifactByteStream: AsyncSequence, Sendable {
    public typealias Element = ByteBuffer
    private let makeBase: @Sendable () -> AsyncThrowingStream<ByteBuffer, any Error>

    public init(_ makeBase: @escaping @Sendable () -> AsyncThrowingStream<ByteBuffer, any Error>) {
        self.makeBase = makeBase
    }

    /// 고정 버퍼들로부터(스텁/시드용) 구성한다.
    public init(buffers: [ByteBuffer]) {
        self.makeBase = {
            AsyncThrowingStream { continuation in
                for buffer in buffers { continuation.yield(buffer) }
                continuation.finish()
            }
        }
    }

    public func makeAsyncIterator() -> AsyncThrowingStream<ByteBuffer, any Error>.AsyncIterator {
        makeBase().makeAsyncIterator()
    }
}

/// 스토리지 접근 실패. 라우트는 `.objectNotFound`를 404(`RegistryReadError.artifactNotFound` 동등)로,
/// 그 외는 500으로 매핑한다(스토리지 내부 오류를 클라이언트에 노출하지 않음).
public enum ArtifactStoreError: Error, Sendable, Equatable {
    /// 객체가 스토리지에 없음(storageKey는 있으나 오브젝트 부재 — 데이터 불일치).
    case objectNotFound
    /// 스토리지가 응답하지 않음/구성 오류 등(메시지는 로깅용 — 클라이언트 비노출).
    case storageUnavailable
}
