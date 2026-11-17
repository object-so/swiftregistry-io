import Foundation
import RegistryCore
import Testing

@Test func localOperatorEnrollmentSeparatesBootstrapFromRecovery() throws {
    let request = try OperatorLocalEnrollment(id: UUID(), invitationID: UUID(), kind: .bootstrap,
        relyingPartyID: "admin.example.com", targetID: nil, incidentID: " INIT-1 ", reason: " First operator ", authority: " local uid and DB role ")
    #expect(request.incidentID == "INIT-1")
    #expect(request.reason == "First operator")
    #expect(request.generation == 1)
    #expect(request.completedAt == nil)
    for kind in [OperatorLocalEnrollmentKind.bootstrap, .recovery] {
        #expect(throws: OperatorLocalEnrollment.ValidationError.invalidTarget) {
            try OperatorLocalEnrollment(id: UUID(), invitationID: UUID(), kind: kind,
                relyingPartyID: "admin.example.com", targetID: kind == .bootstrap ? UUID() : nil,
                incidentID: "INC-1", reason: "Recovery", authority: "Local authority")
        }
    }
}

@Test func localOperatorEnrollmentRejectsMissingOrUnsafeAuditEvidence() {
    for value in ["", "  ", "incident\u{0000}suffix", String(repeating: "a", count: 1001)] {
        #expect(throws: OperatorLocalEnrollment.ValidationError.invalidEvidence) {
            try OperatorLocalEnrollment(id: UUID(), invitationID: UUID(), kind: .recovery,
                relyingPartyID: "admin.example.com", targetID: UUID(), incidentID: "INC-1", reason: value, authority: "Local authority")
        }
        #expect(throws: OperatorLocalEnrollment.ValidationError.invalidEvidence) {
            try OperatorLocalEnrollment(id: UUID(), invitationID: UUID(), kind: .recovery,
                relyingPartyID: "admin.example.com", targetID: UUID(), incidentID: "INC-1", reason: "Recovery", authority: value)
        }
    }
}
