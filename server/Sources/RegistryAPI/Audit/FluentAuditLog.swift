import Fluent
import Foundation
import RegistryCore

/// ``AuditLogging``의 운영 구현. ``AuditRecord``를 불변 ``AuditEvent`` 행으로 만들어 append-only로 저장한다.
/// **best-effort** — 기록 실패는 삼키고(요청 흐름 비파괴) 디버그 로그만 남긴다. FK ID는 대응 라벨이 비어 있으면
/// 떨궈(라벨로 귀속 보존) AuditEvent의 "FK↔라벨" 불변식 위반을 피한다.
struct FluentAuditLog: RequiredAuditLogging {
    let database: any Database

    func record(_ record: AuditRecord) async {
        do { try await persist(record) }
        catch {
            database.logger.debug("감사 이벤트 기록 실패(무시): \(String(reflecting: error))")
        }
    }

    /// Required operations call this on their transaction DB and let errors roll back the mutation.
    func persist(_ record: AuditRecord) async throws {
        let event = try AuditEvent(
            organizationID: Self.isBlank(record.organizationLabel) ? nil : record.organizationID,
            organizationLabel: record.organizationLabel,
            actorID: Self.isBlank(record.actorLabel) ? nil : record.actorUserID,
            actorLabel: record.actorLabel,
            action: record.action,
            subject: record.subject,
            detail: record.detail, outcome: record.outcome)
        event.ip = record.ip
        try await event.create(on: database)
    }

    private static func isBlank(_ value: String?) -> Bool {
        (value?.trimmingCharacters(in: .whitespacesAndNewlines)).map(\.isEmpty) ?? true
    }
}
