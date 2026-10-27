import Foundation
import Vapor
import RegistryCore

/// 보안 이벤트를 **best-effort**로 감사 기록하는 요청 편의 API(#51). ``Request/auditLog``(미구성이면 무시)에
/// ``AuditRecord``를 넘기며, 클라이언트 IP는 ``AuthGuard/clientIP(_:)``로 해석한다(감사·남용 탐지용 텔레메트리,
/// 인가엔 쓰지 않음). `record(_:)`는 비throwing이라 감사 실패가 요청 흐름을 깨지 않는다.
///
/// **비밀(비밀번호·평문 토큰·세션 값)은 절대 인자로 넘기지 않는다** — 호출부는 식별자(UUID·slug·email)와
/// 검증된 라벨만 전달한다. FK ID는 대응 라벨이 비면 ``FluentAuditLog``가 떨군다(라벨로 귀속 보존, label-with-FK).
extension Request {
    func audit(action: String, subject: String, detail: String? = nil,
               organizationID: UUID? = nil, organizationLabel: String? = nil,
               actorUserID: UUID? = nil, actorLabel: String? = nil,
               outcome: AuditOutcome = .unknown) async {
        guard let auditLog else { return }
        await auditLog.record(AuditRecord(
            action: action,
            subject: subject,
            detail: detail,
            organizationID: organizationID,
            organizationLabel: organizationLabel,
            actorUserID: actorUserID,
            actorLabel: actorLabel,
            ip: AuthGuard.clientIP(self), outcome: outcome))
    }
}
