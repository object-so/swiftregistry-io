import Fluent
import Foundation
import RegistryCore

/// ``AuditLogging``의 운영 구현. ``AuditRecord``를 불변 ``AuditEvent`` 행으로 만들어 append-only로 저장한다.
/// **best-effort** — 기록 실패는 삼키고(요청 흐름 비파괴) 디버그 로그만 남긴다. FK ID는 대응 라벨이 비어 있으면
/// 떨궈(라벨로 귀속 보존) AuditEvent의 "FK↔라벨" 불변식 위반을 피한다.
struct FluentAuditLog: AuditLogging {
    let database: any Database

    func record(_ record: AuditRecord) async {
        let orgID = Self.isBlank(record.organizationLabel) ? nil : record.organizationID
        let actorID = Self.isBlank(record.actorLabel) ? nil : record.actorUserID
        do {
            let event = try AuditEvent(
                organizationID: orgID,
                organizationLabel: record.organizationLabel,
                actorID: actorID,
                actorLabel: record.actorLabel,
                action: record.action,
                subject: record.subject,
                detail: record.detail
            )
            event.ip = record.ip
            try await event.create(on: database)
        } catch {
            // 비밀은 남기지 않는다 — 기록 실패 사실만 디버그로.
            database.logger.debug("감사 이벤트 기록 실패(무시): \(String(reflecting: error))")
        }
    }

    private static func isBlank(_ value: String?) -> Bool {
        (value?.trimmingCharacters(in: .whitespacesAndNewlines)).map(\.isEmpty) ?? true
    }
}
