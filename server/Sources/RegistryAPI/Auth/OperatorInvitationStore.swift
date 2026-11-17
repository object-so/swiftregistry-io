import Fluent
import Foundation
import RegistryCore
import SQLKit

struct OperatorInvitationStore: Sendable {
    let database: any Database
    let tokens: TokenHasher
    let origin: OperatorOrigin

    struct Enrollment: Sendable {
        let accountID: UUID
        let email: String
        let challenge: String
        let expiresAt: Date
    }

    func beginEnrollment(token: String, bindingHash: String, now: Date = Date()) async throws -> Enrollment {
        guard token.hasPrefix(TokenHasher.plaintextPrefix), (40...256).contains(token.utf8.count),
              isOperatorTokenHash(bindingHash) else { throw Failure.invalid }
        let hash = tokens.hash(token)
        return try await database.transaction { tx in
            let sql = try await OperatorBootstrapStore.lock(on: tx)
            _ = try await sql.raw("SELECT id FROM operator_invitations WHERE token_hash = \(bind: hash) FOR UPDATE").all()
            guard let invitation = try await OperatorInvitation.query(on: tx).filter(\.$tokenHash == hash).first(),
                  invitation.acceptedAt == nil, invitation.cancelledAt == nil, invitation.expiresAt > now,
                  invitation.$issuer.id == nil || invitation.deliveryConfirmedAt.map({ $0 <= now }) == true else { throw Failure.invalid }
            try await validateIssuer(invitation, on: tx)
            let local = try await OperatorLocalEnrollment.query(on: tx)
                .filter(\.$invitation.$id == invitation.requireID()).first()
            if let local {
                guard local.completedAt == nil, local.relyingPartyID == origin.relyingPartyID else { throw Failure.invalid }
                try await OperatorBootstrapStore(database: tx, tokens: tokens, origin: origin)
                    .validateTarget(local.targetID, on: tx)
            }
            _ = try await sql.raw("SELECT id FROM operator_accounts WHERE email = \(bind: invitation.email) FOR UPDATE").all()
            let account: OperatorAccount
            if let existing = try await OperatorAccount.query(on: tx).filter(\.$email == invitation.email).first() {
                let recovering = local?.kind == .recovery && local?.targetID == existing.id && existing.state == .active
                let keyCount = try await OperatorPasskey.query(on: tx).filter(\.$account.$id == existing.requireID()).count()
                guard recovering || (existing.state == .pending && keyCount == 0) else {
                    throw Failure.existingOperator
                }
                account = existing
            } else {
                account = try OperatorAccount(email: invitation.email, name: "Operator")
                try await account.create(on: tx)
            }
            if account.emailVerifiedAt == nil {
                account.emailVerifiedAt = now
                try await account.update(on: tx)
            }
            let expires = min(invitation.expiresAt, now.addingTimeInterval(300))
            var context = OperatorEnrollmentContext(version: 1, invitationID: try invitation.requireID(),
                operatorID: try account.requireID(), role: invitation.role, origin: origin.origin,
                relyingPartyID: origin.relyingPartyID, expiresAt: expires)
            context.localGeneration = local?.generation
            let challenge = try await OperatorChallengeStore(database: tx, tokens: tokens)
                .issue(operatorID: account.requireID(), purpose: .enrollment, bindingHash: bindingHash,
                       context: JSONEncoder().encode(context), now: now, expiresAt: expires)
            try await OperatorAuthController.audit(actorID: account.requireID(), action: "operator.invitation.email-verified", outcome: "success", on: tx)
            return Enrollment(accountID: try account.requireID(), email: account.email, challenge: challenge, expiresAt: expires)
        }
    }

    func confirmDelivery(invitationID: UUID, tokenHash: String) async throws {
        guard isOperatorTokenHash(tokenHash) else { throw Failure.invalid }
        try await database.transaction { tx in
            let sql = try await OperatorBootstrapStore.lock(on: tx)
            _ = try await sql.raw("SELECT id FROM operator_invitations WHERE id = \(bind: invitationID) FOR UPDATE").all()
            guard let row = try await OperatorInvitation.find(invitationID, on: tx), row.$issuer.id != nil,
                  TokenHasher.constantTimeEquals(row.tokenHash, tokenHash), row.deliveryConfirmedAt == nil,
                  row.acceptedAt == nil, row.cancelledAt == nil, row.expiresAt > Date() else { throw Failure.invalid }
            try await validateIssuer(row, on: tx)
            row.deliveryConfirmedAt = Date()
            try await row.update(on: tx)
            let event = OperatorAuditEvent()
            event.actorID = row.$issuer.id; event.subjectID = invitationID
            event.action = "operator.invitation.delivery-confirmed"; event.outcome = "success"; event.createdAt = Date()
            try await event.create(on: tx)
            guard row.expiresAt > Date() else { throw Failure.invalid }
        }
    }

    func validateIssuer(_ invitation: OperatorInvitation, on tx: any Database) async throws {
        // Issuer-less capabilities are reserved for the separate bootstrap workflow (#592).
        guard let issuerID = invitation.$issuer.id else { return }
        guard let sql = tx as? any SQLDatabase else { throw Failure.sqlRequired }
        _ = try await sql.raw("SELECT id FROM operator_accounts WHERE id = \(bind: issuerID) FOR UPDATE").all()
        guard let issuer = try await OperatorAccount.find(issuerID, on: tx), issuer.state == .active,
              issuer.emailVerifiedAt != nil,
              try await OperatorGrant.query(on: tx).filter(\.$account.$id == issuerID)
                .filter(\.$role == .superadmin).filter(\.$revokedAt == nil).count() > 0,
              try await OperatorPasskey.query(on: tx).filter(\.$account.$id == issuerID)
                .filter(\.$relyingPartyID == origin.relyingPartyID).count() > 0 else { throw Failure.invalid }
    }

    enum Failure: Error { case invalid, existingOperator, sqlRequired }
}
