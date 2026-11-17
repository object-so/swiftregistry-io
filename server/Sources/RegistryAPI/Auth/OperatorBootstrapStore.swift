import Fluent
import Foundation
import RegistryCore
import SQLKit

struct OperatorBootstrapStore: Sendable {
    let database: any Database
    let tokens: TokenHasher
    let origin: OperatorOrigin

    static func lock(on database: any Database) async throws -> any SQLDatabase {
        guard let sql = database as? any SQLDatabase else { throw Failure.sqlRequired }
        let rows = try await sql.raw("SELECT id FROM operator_bootstrap_state WHERE id = 1 FOR UPDATE").all()
        guard rows.count == 1 else { throw Failure.invalidState }
        return sql
    }

    func issue(requestID: UUID, email: String, targetID: UUID?, incidentID: String,
               reason: String, authority: String, reissue: Bool, now: Date = Date()) async throws -> String {
        let identity = try OperatorAccount(email: email, name: "Operator")
        let kind: OperatorLocalEnrollmentKind = targetID == nil ? .bootstrap : .recovery
        let invitationID = UUID()
        let evidence = try OperatorLocalEnrollment(id: requestID, invitationID: invitationID,
            kind: kind, relyingPartyID: origin.relyingPartyID, targetID: targetID,
            incidentID: incidentID, reason: reason, authority: authority, now: now)
        let token = tokens.generate()
        try await database.transaction { tx in
            let sql = try await Self.lock(on: tx)
            if let targetID {
                let initialized = try await sql.raw("SELECT id FROM operator_bootstrap_state WHERE initialized_at IS NOT NULL AND relying_party_id = \(bind: origin.relyingPartyID)").all()
                guard initialized.count == 1 else { throw Failure.invalidState }
                guard let target = try await OperatorAccount.find(targetID, on: tx), target.email == identity.email else {
                    throw Failure.invalidTarget
                }
            }
            if let previous = try await OperatorLocalEnrollment.find(requestID, on: tx) {
                guard reissue, previous.kind == kind, previous.targetID == targetID,
                      previous.relyingPartyID == origin.relyingPartyID,
                      previous.incidentID == evidence.incidentID, previous.completedAt == nil,
                      let invitation = try await OperatorInvitation.find(previous.$invitation.id, on: tx),
                      invitation.email == identity.email, invitation.acceptedAt == nil,
                      invitation.cancelledAt == nil else { throw Failure.requestConflict }
                try await validateTarget(targetID, on: tx)
                invitation.tokenHash = token.hash
                invitation.expiresAt = now.addingTimeInterval(1800)
                try await invitation.update(on: tx)
                previous.generation += 1
                try await previous.update(on: tx)
                // Every outstanding enrollment challenge for this target is obsolete after reissue.
                if let account = try await OperatorAccount.query(on: tx).filter(\.$email == identity.email).first() {
                    try await OperatorChallenge.query(on: tx).filter(\.$account.$id == account.requireID()).delete()
                }
                try await audit(requestID: requestID, evidence: evidence, generation: previous.generation,
                    action: "operator.local-enrollment.reissued", on: sql)
                return
            }
            guard !reissue else { throw Failure.requestConflict }
            if kind == .bootstrap {
                let initialized = try await sql.raw("SELECT id FROM operator_bootstrap_state WHERE initialized_at IS NOT NULL").all()
                guard initialized.isEmpty,
                      try await OperatorAccount.query(on: tx).count() == 0 else { throw Failure.alreadyInitialized }
                try await sql.raw("UPDATE operator_bootstrap_state SET initialized_at = \(bind: now), relying_party_id = \(bind: origin.relyingPartyID) WHERE id = 1").run()
            } else {
                try await validateTarget(targetID, on: tx)
            }
            let invitation = OperatorInvitation()
            invitation.id = invitationID
            invitation.email = identity.email
            invitation.role = .superadmin
            invitation.tokenHash = token.hash
            invitation.expiresAt = now.addingTimeInterval(1800)
            invitation.createdAt = now
            try await invitation.create(on: tx)
            try await evidence.create(on: tx)
            try await audit(requestID: requestID, evidence: evidence, generation: evidence.generation,
                action: "operator.local-enrollment.issued", on: sql)
        }
        return token.plaintext
    }

    func validateTarget(_ id: UUID?, on tx: any Database) async throws {
        guard let id else { return }
        guard let account = try await OperatorAccount.find(id, on: tx), account.state == .active,
              account.emailVerifiedAt != nil,
              try await OperatorGrant.query(on: tx).filter(\.$account.$id == id)
                .filter(\.$role == .superadmin).filter(\.$revokedAt == nil).count() > 0 else {
            throw Failure.invalidTarget
        }
    }

    private func audit(requestID: UUID, evidence: OperatorLocalEnrollment, generation: Int,
                       action: String, on sql: any SQLDatabase) async throws {
        try await sql.raw("""
            INSERT INTO operator_audit_events (id, subject_id, action, outcome, created_at, local_execution_evidence)
            VALUES (gen_random_uuid(), \(bind: requestID), \(bind: action), 'success', clock_timestamp(),
                jsonb_build_object('incident', CAST(\(bind: evidence.incidentID) AS text),
                    'reason', CAST(\(bind: evidence.reason) AS text),
                    'authority', CAST(\(bind: evidence.authority) AS text),
                    'generation', CAST(\(bind: generation) AS integer)))
            """).run()
    }

    enum Failure: Error { case sqlRequired, invalidState, requestConflict, alreadyInitialized, invalidTarget }
}
