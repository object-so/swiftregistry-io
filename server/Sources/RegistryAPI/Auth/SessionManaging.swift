import Foundation
import RegistryCore

/// 세션 영속 계층의 추상화(생성/해석/폐기). 운영은 요청 DB에 바인딩된 ``FluentSessionStore``를, 테스트는 스텁을
/// 주입한다(CI엔 DB 없음). 평문 세션 토큰은 절대 받지 않고(해시만), 폐기는 멱등이다. ``TokenManaging`` 동형 seam.
public protocol SessionManaging: Sendable {
    /// 새 세션 행을 만든다(해시만 저장). 반환은 식별 메타데이터.
    func create(_ record: NewSessionRecord) async throws -> StoredSession
    /// 검증 당시 비밀번호 해시를 사용자 행 잠금 안에서 재확인하고 세션·주체·필수 성공 감사를 원자적으로 저장한다.
    func createForLogin(_ record: NewSessionRecord, expectedPasswordHash: String) async throws -> AuthenticatedActor
    /// 세션 토큰 해시로 인증 주체를 해석한다. 만료/폐기/없음이면 nil(인증 거부).
    func resolveActor(tokenHash: String, now: Date) async throws -> AuthenticatedActor?
    /// 세션을 폐기한다(행 삭제). **멱등** — 없어도 성공.
    func revoke(tokenHash: String) async throws
}

/// 새 세션의 영속 입력. `tokenHash`는 소문자 SHA-256 hex(peppered) — 평문은 담지 않는다.
public struct NewSessionRecord: Sendable {
    public let userID: UUID
    public let tokenHash: String
    public let expiresAt: Date

    public init(userID: UUID, tokenHash: String, expiresAt: Date) {
        self.userID = userID
        self.tokenHash = tokenHash
        self.expiresAt = expiresAt
    }
}

/// 생성된 세션의 식별 메타데이터(비밀 제외).
public struct StoredSession: Sendable, Equatable {
    public let id: UUID
    public let userID: UUID
    public let expiresAt: Date

    public init(id: UUID, userID: UUID, expiresAt: Date) {
        self.id = id
        self.userID = userID
        self.expiresAt = expiresAt
    }
}

/// 세션 스토어 실패 사유.
public enum SessionStoreError: Error, Sendable, Equatable {
    /// token_hash UNIQUE 위반(사실상 불가능) → 500(중복 확인 oracle 없이 일반 메시지).
    case hashCollision
    /// 생성한 로그인 세션의 주체를 해석할 수 없어 발급을 롤백한다.
    case actorUnavailable
    /// The password changed after verification; the caller must authenticate again.
    case secondFactorRequired
    case credentialsChanged
}
