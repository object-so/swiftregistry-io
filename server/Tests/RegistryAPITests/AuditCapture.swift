import Foundation
@testable import RegistryAPI

/// 감사 기록을 캡처하는 테스트 스텁(#51). `record(_:)`로 받은 ``AuditRecord``를 보관해 각 라우트 테스트가
/// 액션/주체/행위자·비밀 미포함을 검증한다. `AuditLogging.record`는 비throwing이라 스텁도 그대로 따른다.
actor CapturingAuditLog: RequiredAuditLogging {
    private(set) var records: [AuditRecord] = []
    func record(_ record: AuditRecord) async { records.append(record) }
    func persist(_ record: AuditRecord) async throws { records.append(record) }
    func all() -> [AuditRecord] { records }
    func first(action: String) -> AuditRecord? { records.first { $0.action == action } }

    /// 어떤 캡처 레코드의 어느 텍스트 필드에도 `needle`(비밀)이 들어 있지 않음을 검증한다.
    func leaks(_ needle: String) -> Bool {
        records.contains { rec in
            [rec.subject, rec.detail, rec.actorLabel, rec.organizationLabel].compactMap { $0 }
                .contains { $0.contains(needle) }
        }
    }
}
