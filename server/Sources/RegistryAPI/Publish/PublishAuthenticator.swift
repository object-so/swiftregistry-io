import Foundation
import RegistryCore

/// 발행(publish) 요청의 인증 주체. 토큰을 해석해 얻은 신원으로 감사 이벤트의 actor/organization 라벨과
/// 권한(scope) 검사를 수행한다. Phase 3는 최소 인증(Bearer 토큰 + write scope)만 다루며, 본격적인
/// 사용자/조직/권한 모델은 Phase 4가 이 신원 경계를 이어받는다.
public struct PublishIdentity: Sendable, Equatable {
    public let tokenID: UUID?
    public let userID: UUID?
    public let organizationID: UUID?
    /// 감사용 actor 라벨(예: 토큰 이름). **시크릿/평문 토큰을 담지 않는다.**
    public let actorLabel: String?
    public let organizationLabel: String?
    public let scopes: [TokenScope]

    public init(tokenID: UUID? = nil, userID: UUID? = nil, organizationID: UUID? = nil,
                actorLabel: String? = nil, organizationLabel: String? = nil, scopes: [TokenScope]) {
        self.tokenID = tokenID
        self.userID = userID
        self.organizationID = organizationID
        self.actorLabel = actorLabel
        self.organizationLabel = organizationLabel
        self.scopes = scopes
    }

    /// 주어진 scope를 보유하는가.
    public func hasScope(_ scope: TokenScope) -> Bool { scopes.contains(scope) }
}

/// publish 인증 실패 사유. ``AuthGuard``가 401/403으로 매핑한다(상세는 노출 최소화).
public enum AuthError: Error, Sendable, Equatable {
    case missingCredentials   // Authorization: Bearer 헤더 없음 -> 401
    case invalidToken         // 일치하는 토큰 없음 -> 401
    case expired              // expiresAt 경과 -> 401
}

/// 제시된 Bearer 토큰을 ``PublishIdentity``로 해석하는 추상화. 운영 구현은 토큰 평문을 SHA-256으로
/// 해시해 `Token.tokenHash`와 대조하며(평문은 절대 로그/저장하지 않음), 테스트는 스텁을 주입한다.
/// Phase 4가 이 인터페이스를 그대로 교체(사용자/조직/권한 모델)할 수 있다.
public protocol PublishAuthenticator: Sendable {
    /// Bearer 토큰 평문을 신원으로 해석한다. 실패 시 ``AuthError``.
    func authenticate(bearer: String) async throws -> PublishIdentity
}
