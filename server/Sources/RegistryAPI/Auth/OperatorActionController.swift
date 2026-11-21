import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor
import WebAuthn

extension OperatorAuthController {
    struct ActionCompletion: Decodable, Sendable {
        let action: OperatorSensitiveAction
        let locale: String
        let credential: AuthenticationCredential
    }

    struct ActionResult: Content {
        let invitationID: UUID?
        let operatorID: UUID?
        var auditExport: [OperatorAuditItem]? = nil
        var operationID: UUID? = nil
    }

    func actionOptions(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let actor = req.operatorActor, let tokens = req.application.tokenHasher,
              let session = req.cookies[OperatorCookie.sessionName(production: req.application.environment == .production)]?.string
        else { throw Abort(.unauthorized) }
        let action = try req.content.decode(OperatorSensitiveAction.self)
        try requireAction(action.key, actor: actor)
        let binding = tokens.generate().plaintext, now = Date()
        let context = try OperatorActionContext(operatorID: actor.id, sessionHash: tokens.hash(session), origin: origin, action: action, now: now)
        let challenge = try await OperatorChallengeStore(database: req.db, tokens: tokens)
            .issue(operatorID: actor.id, purpose: .reauthentication, bindingHash: Self.bindingHash(binding, tokens: tokens),
                   context: JSONEncoder().encode(context), now: now, expiresAt: context.expiresAt)
        let response = Response(status: .ok)
        try response.content.encode(PasskeyController.AuthenticationOptions(challenge: challenge,
            rpId: origin.relyingPartyID, timeout: 300_000, userVerification: "required"))
        let production = req.application.environment == .production
        response.cookies[OperatorCookie.challengeName(production: production)] = .init(string: binding,
            maxAge: 300, path: "/", isSecure: production, isHTTPOnly: true, sameSite: .strict)
        return response
    }

    private func requireAction(_ key: OperatorActionKey, actor: OperatorActor) throws {
        guard actor.roles.contains(key.requiredRole) else { throw Abort(.forbidden) }
    }

    func completeAction(_ req: Request) async throws -> ActionResult {
        try AuthController.requireJSON(req)
        let production = req.application.environment == .production
        guard let actor = req.operatorActor, let tokens = req.application.tokenHasher,
              let session = req.cookies[OperatorCookie.sessionName(production: production)]?.string,
              let binding = req.cookies[OperatorCookie.challengeName(production: production)]?.string else { throw Abort(.unauthorized) }
        let body = try req.content.decode(ActionCompletion.self)
        try requireAction(body.action.key, actor: actor)
        guard ["ko", "en", "ja"].contains(body.locale) else { throw Abort(.badRequest) }
        if case .invite = body.action, req.application.invitationMailSender == nil { throw Abort(.serviceUnavailable) }
        let assertion = try req.content.decode(PasskeyController.Assertion.self)
        struct Envelope: Decodable { let credential: PasskeyController.ClientEnvelope }
        let envelope = try req.content.decode(Envelope.self).credential
        let client = try JSONDecoder().decode(PasskeyController.ClientData.self,
            from: PasskeyController.decode(envelope.response.clientDataJSON))
        let sessionHash = tokens.hash(session), generated = tokens.generate(), newID = UUID()
        let completed: (id: UUID, auditExport: [OperatorAuditItem]?)
        do {
            let payload = try await OperatorChallengeStore(database: req.db, tokens: tokens)
                .consume(challenge: client.challenge, operatorID: actor.id, purpose: .reauthentication,
                         bindingHash: Self.bindingHash(binding, tokens: tokens))
            let context = try JSONDecoder().decode(OperatorActionContext.self, from: payload)
            guard context.matches(operatorID: actor.id, sessionHash: sessionHash, origin: origin, action: body.action) else { throw Abort(.unauthorized) }
            let credentialID = PasskeyController.base64(try PasskeyController.decode(envelope.id))
            completed = try await req.db.transaction { tx in
                guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
                if case .changeRole = body.action {
                    _ = try await sql.raw("SELECT id FROM operator_bootstrap_state WHERE id = 1 FOR UPDATE").all()
                }
                // Match enrollment's invitation -> issuer lock order when cancelling.
                if case let .cancelInvitation(id) = body.action {
                    _ = try await sql.raw("SELECT id FROM operator_invitations WHERE id = \(bind: id) FOR UPDATE").all()
                }
                _ = try await sql.raw("SELECT id FROM operator_accounts WHERE id = \(bind: actor.id) FOR UPDATE").all()
                _ = try await sql.raw("SELECT id FROM operator_sessions WHERE token_hash = \(bind: sessionHash) FOR UPDATE").all()
                guard let account = try await OperatorAccount.find(actor.id, on: tx), account.state == .active, account.emailVerifiedAt != nil,
                      let current = try await OperatorSession.query(on: tx).filter(\.$tokenHash == sessionHash).first(),
                      current.$account.id == actor.id, current.revokedAt == nil, current.authenticatedAt <= Date(),
                      current.expiresAt > Date(), current.idleExpiresAt > Date(),
                      try await OperatorGrant.query(on: tx).filter(\.$account.$id == actor.id)
                        .filter(\.$role == body.action.key.requiredRole).filter(\.$revokedAt == nil).count() > 0,
                      let key = try await OperatorPasskey.query(on: tx).filter(\.$account.$id == actor.id)
                        .filter(\.$credentialID == credentialID).filter(\.$relyingPartyID == origin.relyingPartyID).first(),
                      let count = UInt32(exactly: key.signCount) else { throw Abort(.unauthorized) }
                let manager = WebAuthnManager(configuration: .init(relyingPartyID: origin.relyingPartyID,
                    relyingPartyName: "Swift Registry Operators", relyingPartyOrigin: origin.origin))
                let verified = try manager.finishAuthentication(credential: assertion.credential,
                    expectedChallenge: Array(PasskeyController.decode(client.challenge)), credentialPublicKey: Array(key.publicKey),
                    credentialCurrentSignCount: count, requireUserVerification: true)
                key.signCount = Int64(verified.newSignCount); key.lastUsedAt = Date(); try await key.update(on: tx)
                let result: UUID
                var auditExport: [OperatorAuditItem]? = nil
                switch body.action {
                case .exportAudit:
                    result = newID
                    auditExport = try await Self.auditItems(on: tx, limit: 1000)
                case let .invite(email, role):
                    let row = OperatorInvitation()
                    row.id = newID; row.email = email; row.role = role; row.tokenHash = generated.hash
                    row.$issuer.id = actor.id; row.createdAt = Date(); row.expiresAt = row.createdAt.addingTimeInterval(1800)
                    try await row.create(on: tx)
                    result = newID
                case let .cancelInvitation(id):
                    guard let row = try await OperatorInvitation.find(id, on: tx), row.acceptedAt == nil,
                          row.cancelledAt == nil, row.expiresAt > Date(), row.$issuer.id != nil else { throw Abort(.unauthorized) }
                    row.cancelledAt = Date(); try await row.update(on: tx); result = id
                case let .changeRole(id, role, grant, _):
                    result = try await Self.changeRole(id: id, role: role, grant: grant, on: tx)
                }
                let event = OperatorAuditEvent()
                event.actorID = actor.id; event.subjectID = result; event.outcome = "success"; event.createdAt = Date()
                switch body.action {
                case let .exportAudit(reason):
                    event.action = "operator.audit.export"
                    event.reason = reason
                case .invite: event.action = "operator.invitation.created"
                case .cancelInvitation: event.action = "operator.invitation.cancelled"
                case let .changeRole(_, role, grant, reason):
                    event.reason = reason
                    event.action = "operator.role." + role.rawValue + (grant ? ".granted" : ".revoked")
                }
                try await event.create(on: tx)
                guard context.matches(operatorID: actor.id, sessionHash: sessionHash, origin: origin, action: body.action),
                      current.expiresAt > Date(), current.idleExpiresAt > Date() else { throw Abort(.unauthorized) }
                return (result, auditExport)
            }
        } catch {
            try await Self.audit(actorID: actor.id, action: "operator.action.denied", outcome: "denied", on: req.db)
            throw Abort(.unauthorized)
        }
        if let items = completed.auditExport {
            return ActionResult(invitationID: nil, operatorID: nil, auditExport: items, operationID: completed.id)
        }
        let invitationID = completed.id
        if case let .invite(email, _) = body.action {
            do {
                guard let sender = req.application.invitationMailSender else { throw MailMessageError.unavailable }
                var link = URLComponents(string: origin.origin)
                link?.path = "/\(body.locale)/operator-invitation"; link?.fragment = "token=" + generated.plaintext
                guard let url = link?.url else { throw MailMessageError.invalidMessage }
                let subject: String
                switch body.locale {
                case "ko": subject = "Swift Registry 운영자 초대"
                case "ja": subject = "Swift Registry 運営者への招待"
                default: subject = "Swift Registry operator invitation"
                }
                try await sender.send(to: email, subject: subject, text: subject + "\n\n" + url.absoluteString)
                try await OperatorInvitationStore(database: req.db, tokens: tokens, origin: origin)
                    .confirmDelivery(invitationID: invitationID, tokenHash: generated.hash)
            } catch {
                do {
                    try await req.db.transaction { tx in
                        guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
                        _ = try await sql.raw("SELECT id FROM operator_invitations WHERE id = \(bind: invitationID) FOR UPDATE").all()
                        guard let row = try await OperatorInvitation.find(invitationID, on: tx), row.acceptedAt == nil else { return }
                        row.cancelledAt = Date(); try await row.update(on: tx)
                        try await Self.audit(actorID: actor.id, action: "operator.invitation.delivery-failed", outcome: "denied", on: tx)
                    }
                } catch { throw Abort(.serviceUnavailable) }
                throw Abort(.serviceUnavailable)
            }
        }
        if case .changeRole = body.action {
            return ActionResult(invitationID: nil, operatorID: invitationID)
        }
        return ActionResult(invitationID: invitationID, operatorID: nil)
    }

    private static func changeRole(id: UUID, role: OperatorRole, grant: Bool, on database: any Database) async throws -> UUID {
        guard let account = try await OperatorAccount.find(id, on: database),
              account.state == .active, account.emailVerifiedAt != nil else { throw Abort(.unauthorized) }
        let existing = try await OperatorGrant.query(on: database).filter(\.$account.$id == id).filter(\.$role == role).first()
        if let existing {
            guard (existing.revokedAt != nil) == grant else { return id }
            existing.revokedAt = grant ? nil : Date()
            try await existing.update(on: database)
        } else if grant {
            let row = OperatorGrant()
            row.$account.id = id; row.role = role; row.createdAt = Date()
            try await row.create(on: database)
        }
        return id
    }
}
