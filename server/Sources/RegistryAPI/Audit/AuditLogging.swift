import Foundation
import RegistryCore

/// 선택적인 best-effort 감사 adapter. 필수 보안 작업은 ``RequiredAuditLogging/persist(_:)``를 사용한다.
/// 성공 발행·정책 warning은 스토어 트랜잭션에서 기록하고, 거부 경로는 의도된 응답 전에 필수 저장한다.
/// `record(_:)`의 오류 무시는 필수 저장의 대체 경로가 아니다.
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
