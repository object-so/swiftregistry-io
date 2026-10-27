import Foundation
import RegistryCore

/// 감사 이벤트 기록 추상화(**실패/거부 경로용**, best-effort). 성공 발행 감사는 ``FluentPublishStore``가 발행
/// 트랜잭션 내에서 원자적으로 남기지만, 인증/검증/중복 실패는 트랜잭션 밖이므로 이 seam이 별도로 기록한다.
/// `record(_:)`는 **절대 throw하지 않는다** — 감사 기록 실패가 요청 처리를 깨뜨려선 안 된다(이미 오류 응답 중).
/// 운영은 요청 DB에 바인딩된 ``FluentAuditLog``를, 테스트는 스텁을 주입한다(CI엔 DB 없음).
public protocol AuditLogging: Sendable {
    func record(_ record: AuditRecord) async
}

/// 감사 저장 실패를 호출자에게 전달하는 필수 기록 경로.
public protocol RequiredAuditLogging: AuditLogging {
    func persist(_ record: AuditRecord) async throws
}

/// 감사 기록 입력(비밀 제외). FK ID는 선택이며, 대응 라벨이 없으면 ``FluentAuditLog``가 FK를 떨군다(라벨로 귀속 보존).
public struct AuditRecord: Sendable {
    public let action: String
    public let subject: String
    public let outcome: AuditOutcome
    public let detail: String?
    public let organizationID: UUID?
    public let organizationLabel: String?
    public let actorUserID: UUID?
    public let actorLabel: String?
    public let ip: String?

    public init(action: String, subject: String, detail: String? = nil,
                organizationID: UUID? = nil, organizationLabel: String? = nil,
                actorUserID: UUID? = nil, actorLabel: String? = nil, ip: String? = nil,
                outcome: AuditOutcome = .unknown) {
        self.action = action
        self.subject = subject
        self.outcome = outcome
        self.detail = detail
        self.organizationID = organizationID
        self.organizationLabel = organizationLabel
        self.actorUserID = actorUserID
        self.actorLabel = actorLabel
        self.ip = ip
    }
}
