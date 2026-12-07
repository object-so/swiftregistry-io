import Foundation
import RegistryCore

/// 발행(publish) 요청의 인증 주체. 토큰을 해석해 얻은 신원으로 감사 이벤트의 actor/organization 라벨과
/// 권한(scope) 검사를 수행한다. Phase 3는 최소 인증(Bearer 토큰 + write scope)만 다루며, 본격적인
/// 사용자/조직/권한 모델은 Phase 4가 이 신원 경계를 이어받는다.
public struct PublishIdentity: Sendable, Equatable {
    public let tokenID: UUID?
    public let serviceAccountID: UUID?
    public let serviceCredentialID: UUID?
    public let trustedPublishingCredentialID: UUID?
    public let userID: UUID?
    public let organizationID: UUID?
    /// 감사용 actor 라벨(예: 토큰 이름). **시크릿/평문 토큰을 담지 않는다.**
    public let actorLabel: String?
    public let organizationLabel: String?
    public let scopes: [TokenScope]

    public init(tokenID: UUID? = nil, userID: UUID? = nil, organizationID: UUID? = nil,
                serviceAccountID: UUID? = nil, serviceCredentialID: UUID? = nil,
                trustedPublishingCredentialID: UUID? = nil, actorLabel: String? = nil, organizationLabel: String? = nil, scopes: [TokenScope]) {
        self.tokenID = tokenID
        self.serviceAccountID = serviceAccountID
        self.serviceCredentialID = serviceCredentialID
        self.trustedPublishingCredentialID = trustedPublishingCredentialID
        self.userID = userID
        self.organizationID = organizationID
        self.actorLabel = actorLabel
        self.organizationLabel = organizationLabel
        self.scopes = scopes
    }

    public var packagePrincipal: PackagePrincipal? {
        guard trustedPublishingCredentialID == nil, let organizationID else { return nil }
        if serviceAccountID != nil || serviceCredentialID != nil {
            guard serviceAccountID != nil, let serviceCredentialID, tokenID == nil, userID == nil else { return nil }
            return .serviceCredential(credentialID: serviceCredentialID, organizationID: organizationID)
        }
        return tokenID.map { .token(tokenID: $0, organizationID: organizationID) }
    }

    /// 주어진 scope를 **그대로** 보유하는가(평면 멤버십 — 계층·레거시 매핑 없음).
    /// - Warning: **인가 판정에 쓰지 마라.** 인가는 스코프 계층·레거시 브리지를 거치는 ``Permission/tokenGrants(_:_:)``
    ///   를 써야 한다. 이 메서드로 `package:publish`를 검사하면 레거시 `write` 토큰을 놓치고(과소 부여),
    ///   레거시 값을 검사하면 dead-deny가 된다. 편의·테스트용 접근자일 뿐이다.
    public func hasScope(_ scope: TokenScope) -> Bool { scopes.contains(scope) }
}

/// publish 인증 실패 사유. ``AuthGuard``가 401/403으로 매핑한다(상세는 노출 최소화).
public enum AuthError: Error, Sendable, Equatable {
    case missingCredentials   // Authorization: Bearer 헤더 없음 -> 401
    case invalidToken         // 일치하는 토큰 없음 -> 401
    case expired              // expiresAt 경과 -> 401
}

/// 제시된 Bearer 토큰을 ``PublishIdentity``로 해석하는 추상화. 운영 구현은 토큰 평문을 **peppered SHA-256**
/// (``TokenHasher``)으로 해시해 `Token.tokenHash`와 대조하며(평문은 절대 로그/저장하지 않음), 테스트는 스텁을
/// 주입한다. `clientIP`는 인증 성공 시 `last_used_ip` 기록에 쓰인다(감사·남용 탐지).
public protocol PublishAuthenticator: Sendable {
    /// Bearer 토큰 평문을 신원으로 해석한다. 실패 시 ``AuthError``. `clientIP`는 last-used 기록용(없으면 미기록).
    func authenticate(bearer: String, clientIP: String?) async throws -> PublishIdentity
}
