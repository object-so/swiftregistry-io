import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor
import WebAuthn

private struct OperatorBusinessFailure: Error {
    let status: HTTPResponseStatus
}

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
        var registrationID: UUID?
        var exceptionID: UUID?
        var releaseID: UUID? = nil
        var quarantined: Bool? = nil
        var paymentCancellationStatus: String? = nil
    }

    private struct ReleaseLookup: Content {
        let scope: String
        let name: String
        let version: String
    }

    struct OperatorRelease: Content {
        let releaseID: UUID
        let scope: String
        let name: String
        let version: String
        let quarantined: Bool
    }

    func lookupOperatorRelease(_ req: Request) async throws -> OperatorRelease {
        try AuthController.requireJSON(req)
        guard let actor = req.operatorActor else { throw Abort(.unauthorized) }
        try requireAction(.quarantineRelease, actor: actor)
        let input = try req.content.decode(ReleaseLookup.self)
        guard let scope = try? Scope(input.scope).value,
              let name = try? PackageName(input.name).value,
              let version = try? SemanticVersion(input.version).precedenceDescription else { throw Abort(.badRequest) }
        guard let sql = req.db as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
        let row = try await sql.raw("""
            SELECT r.id AS "releaseID", s.name AS scope, p.name AS name, r.version,
                   q.release_id IS NOT NULL AS quarantined
            FROM releases r
            JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id
            LEFT JOIN release_quarantines q ON q.release_id = r.id
            WHERE s.name = \(bind: scope) AND p.name = \(bind: name) AND r.version = \(bind: version)
            """).first(decoding: OperatorRelease.self)
        guard let row else { throw Abort(.notFound) }
        return row
    }

    private struct TrustedPublisherReview: Content {
        let id: UUID
        let organizationID: UUID
        let packageID: UUID
        let scope: String
        let packageName: String
        let epoch: UUID
        let policy: GitHubTrustedPublishing
    }

    func lookupTrustedPublisher(_ req: Request) async throws -> Response {
        guard let actor = req.operatorActor else { throw Abort(.unauthorized) }
        try requireAction(.activateTrustedPublisher, actor: actor)
        guard req.application.trustedPublishingKeys != nil else { throw Abort(.notFound) }
        let id = try OrgController.uuidParam(req, "registrationID")
        let sql = try PublishJobs.sql(req.db)
        guard let row = try await sql.raw("""
            SELECT r.organization_id, r.package_id, s.name AS scope, p.name AS package_name, r.epoch, r.policy_json
            FROM trusted_publisher_registrations r
            JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id AND s.organization_id = r.organization_id
            WHERE r.id = \(bind: id) AND r.disabled_at IS NOT NULL AND r.revoked_at IS NULL
            """).first() else { throw Abort(.notFound) }
        let policy = try JSONDecoder().decode(GitHubTrustedPublishing.self,
            from: Data(row.decode(column: "policy_json", as: String.self).utf8))
        let review = try TrustedPublisherReview(id: id, organizationID: row.decode(column: "organization_id"),
            packageID: row.decode(column: "package_id"), scope: row.decode(column: "scope"),
            packageName: row.decode(column: "package_name"), epoch: row.decode(column: "epoch"), policy: policy)
        let response = Response(status: .ok, headers: ["Cache-Control": "private, no-store"])
        try response.content.encode(review)
        return response
    }

    static func activateTrustedPublisher(_ id: UUID, epoch: UUID, on sql: any SQLDatabase) async throws {
        guard try await sql.raw("""
            SELECT r.id FROM trusted_publisher_registrations r
            JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id AND s.organization_id = r.organization_id
            WHERE r.id = \(bind: id) AND r.epoch = \(bind: epoch)
              AND r.disabled_at IS NOT NULL AND r.revoked_at IS NULL
            FOR UPDATE OF r FOR SHARE OF p, s
            """).first() != nil else { throw Abort(.conflict) }
        try await sql.raw("""
            UPDATE trusted_publisher_registrations SET disabled_at = NULL WHERE id = \(bind: id)
            """).run()
    }

    func lookupSupplyChainCandidate(_ req: Request) async throws -> Response {
        guard let actor = req.operatorActor else { throw Abort(.unauthorized) }
        try requireAction(.approveSupplyChainException, actor: actor)
        let id = try OrgController.uuidParam(req, "candidateID")
        let review = try await OperatorSupplyChainExceptions.review(id, on: PublishJobs.sql(req.db))
        let response = Response(status: .ok, headers: ["Cache-Control": "private, no-store"])
        try response.content.encode(review)
        return response
    }

    func actionOptions(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let actor = req.operatorActor, let tokens = req.application.tokenHasher,
              let session = req.cookies[OperatorCookie.sessionName(production: req.application.environment == .production)]?.string
        else { throw Abort(.unauthorized) }
        let action = try req.content.decode(OperatorSensitiveAction.self)
        try requireAction(action.key, actor: actor)
        if action.key == .activateTrustedPublisher, req.application.trustedPublishingKeys == nil { throw Abort(.notFound) }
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
        guard key.allowedRoles.contains(where: actor.roles.contains) else { throw Abort(.forbidden) }
    }

    func completeAction(_ req: Request) async throws -> ActionResult {
        try AuthController.requireJSON(req)
        let production = req.application.environment == .production
        guard let actor = req.operatorActor, let tokens = req.application.tokenHasher,
              let session = req.cookies[OperatorCookie.sessionName(production: production)]?.string,
              let binding = req.cookies[OperatorCookie.challengeName(production: production)]?.string else { throw Abort(.unauthorized) }
        let body = try req.content.decode(ActionCompletion.self)
        try requireAction(body.action.key, actor: actor)
        if body.action.key == .activateTrustedPublisher, req.application.trustedPublishingKeys == nil { throw Abort(.notFound) }
        guard ["ko", "en", "ja"].contains(body.locale) else { throw Abort(.badRequest) }
        if case .invite = body.action, req.application.invitationMailSender == nil { throw Abort(.serviceUnavailable) }
        let assertion = try req.content.decode(PasskeyController.Assertion.self)
        struct Envelope: Decodable { let credential: PasskeyController.ClientEnvelope }
        let envelope = try req.content.decode(Envelope.self).credential
        let client = try JSONDecoder().decode(PasskeyController.ClientData.self,
            from: PasskeyController.decode(envelope.response.clientDataJSON))
        let sessionHash = tokens.hash(session), generated = tokens.generate(), newID = UUID()
        typealias Completion = (id: UUID, auditExport: [OperatorAuditItem]?, proofExpiresAt: Date)
        let completed: Completion
        do {
            let payload = try await OperatorChallengeStore(database: req.db, tokens: tokens)
                .consume(challenge: client.challenge, operatorID: actor.id, purpose: .reauthentication,
                         bindingHash: Self.bindingHash(binding, tokens: tokens))
            let context = try JSONDecoder().decode(OperatorActionContext.self, from: payload)
            guard context.matches(operatorID: actor.id, sessionHash: sessionHash, origin: origin, action: body.action) else { throw Abort(.unauthorized) }
            let credentialID = PasskeyController.base64(try PasskeyController.decode(envelope.id))
            let outcome: Result<Completion, OperatorBusinessFailure> = try await req.db.transaction { tx in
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
                        .filter(\.$role ~~ body.action.key.allowedRoles).filter(\.$revokedAt == nil).count() > 0,
                      let key = try await OperatorPasskey.query(on: tx).filter(\.$account.$id == actor.id)
                        .filter(\.$credentialID == credentialID).filter(\.$relyingPartyID == origin.relyingPartyID).first(),
                      let count = UInt32(exactly: key.signCount) else { throw Abort(.unauthorized) }
                let manager = WebAuthnManager(configuration: .init(relyingPartyID: origin.relyingPartyID,
                    relyingPartyName: "Swift Registry Operators", relyingPartyOrigin: origin.origin))
                let verified = try manager.finishAuthentication(credential: assertion.credential,
                    expectedChallenge: Array(PasskeyController.decode(client.challenge)), credentialPublicKey: Array(key.publicKey),
                    credentialCurrentSignCount: count, requireUserVerification: true)
                key.signCount = Int64(verified.newSignCount); key.lastUsedAt = Date(); try await key.update(on: tx)
                try await sql.raw("SAVEPOINT operator_action").run()
                let result: UUID
                var auditExport: [OperatorAuditItem]? = nil
                do {
                    switch body.action {
                    case let .approveSupplyChainException(input, reason):
                        result = try await OperatorSupplyChainExceptions.approve(input, reason: reason, actor: actor.id, on: sql)
                    case let .revokeSupplyChainException(id, _):
                        try await OperatorSupplyChainExceptions.revoke(id, on: sql)
                        result = id
                    case let .activateTrustedPublisher(id, epoch, _):
                        try await Self.activateTrustedPublisher(id, epoch: epoch, on: sql)
                        result = id
                    case let .releaseQuarantine(id, quarantined, _):
                        guard try await sql.raw("SELECT id FROM releases WHERE id = \(bind: id) FOR UPDATE").first() != nil
                        else { throw Abort(.notFound) }
                        let existing = try await ReleaseQuarantine.find(id, on: tx)
                        if quarantined, existing == nil {
                            let row = ReleaseQuarantine()
                            row.id = id; row.createdAt = Date()
                            try await row.create(on: tx)
                        } else if !quarantined, let existing {
                            try await existing.delete(on: tx)
                        }
                        result = id
                    case let .cancelPayment(attemptID, amount, expectedBalance, _):
                        guard let client = req.application.tossClient,
                              client.environment != "live" || Environment.get("OPERATOR_PAYMENT_LIVE_CANCEL_ENABLED") == "true",
                              try await sql.raw("SELECT id FROM billing_payment_attempts WHERE id = \(bind: attemptID) FOR UPDATE").first() != nil,
                              let attempt = try await BillingPaymentAttempt.find(attemptID, on: tx),
                              attempt.completed, !attempt.reconciliationPending,
                              ["paid", "partial_canceled"].contains(attempt.paymentStatus),
                              attempt.environment == client.environment,
                              attempt.balanceWon == expectedBalance else { throw Abort(.conflict) }
                        let frozen = try BillingReconciliation.request(attempt)
                        guard frozen.credentialID == client.credentialID, frozen.environment == client.environment,
                              frozen.orderID == attempt.orderID, frozen.organizationID == attempt.$organization.id else {
                            throw Abort(.conflict)
                        }
                        // Infer only the operator_payment_cancellation_pending partial unique index.
                        guard try await sql.raw("""
                            INSERT INTO operator_payment_cancellations
                                (id, attempt_id, actor_id, amount_won, expected_balance_won, credential_id, created_at)
                            VALUES (\(bind: newID), \(bind: attemptID), \(bind: actor.id), \(bind: amount),
                                    \(bind: expectedBalance), \(bind: client.credentialID), \(bind: Date()))
                            ON CONFLICT (attempt_id) WHERE completed_at IS NULL DO NOTHING RETURNING id
                            """).first() != nil else { throw Abort(.conflict) }
                        result = newID
                    case let .closePaymentCancellation(id, _):
                        _ = try await sql.raw("SELECT id FROM operator_payment_cancellations WHERE id = \(bind: id) FOR UPDATE").all()
                        guard let row = try await OperatorPaymentCancellation.find(id, on: tx) else { throw Abort(.notFound) }
                        guard row.completedAt == nil, row.credentialID == req.application.tossClient?.credentialID,
                              Date().timeIntervalSince(row.createdAt) >= OperatorPaymentCancellationService.closureDelay
                        else { throw Abort(.conflict) }
                        result = id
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
                              row.cancelledAt == nil, row.expiresAt > Date(), row.$issuer.id != nil else { throw Abort(.conflict) }
                        row.cancelledAt = Date(); try await row.update(on: tx); result = id
                    case let .changeRole(id, role, grant, _):
                        result = try await Self.changeRole(id: id, role: role, grant: grant, on: tx)
                    }
                } catch let failure as Abort where failure.status == .notFound || failure.status == .conflict {
                    try await sql.raw("ROLLBACK TO SAVEPOINT operator_action").run()
                    return .failure(OperatorBusinessFailure(status: failure.status))
                } catch where String(reflecting: error).contains("last active superadmin must be preserved") {
                    // The operator_last_superadmin trigger is the only authority for this rule.
                    try await sql.raw("ROLLBACK TO SAVEPOINT operator_action").run()
                    return .failure(OperatorBusinessFailure(status: .conflict))
                }
                let event = OperatorAuditEvent()
                event.actorID = actor.id; event.subjectID = result; event.outcome = "success"; event.createdAt = Date()
                switch body.action {
                case let .approveSupplyChainException(_, reason):
                    event.action = "operator.supply-chain-exception.approved"
                    event.reason = reason
                case let .revokeSupplyChainException(_, reason):
                    event.action = "operator.supply-chain-exception.revoked"
                    event.reason = reason
                case let .activateTrustedPublisher(_, _, reason):
                    event.action = "operator.trusted-publisher.activated"
                    event.reason = reason
                case let .releaseQuarantine(_, quarantined, reason):
                    event.action = quarantined ? "operator.release.quarantined" : "operator.release.restored"
                    event.reason = reason
                case let .closePaymentCancellation(_, reason):
                    event.action = "operator.payment.cancellation-closure-requested"
                    event.outcome = "pending"
                    event.reason = reason
                case let .cancelPayment(_, _, _, reason):
                    event.action = "operator.payment.cancellation-requested"
                    event.outcome = "pending"
                    event.reason = reason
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
                return .success((result, auditExport, min(context.expiresAt, current.expiresAt, current.idleExpiresAt)))
            }
            completed = try outcome.get()
        } catch {
            try await Self.audit(actorID: actor.id, subjectID: body.action.subjectID, action: "operator.action.denied", outcome: "denied", on: req.db)
            throw Abort((error as? OperatorBusinessFailure)?.status ?? .unauthorized)
        }
        if let items = completed.auditExport {
            return ActionResult(invitationID: nil, operatorID: nil, auditExport: items, operationID: completed.id)
        }
        if case let .releaseQuarantine(id, quarantined, _) = body.action {
            return ActionResult(invitationID: nil, operatorID: nil, releaseID: id, quarantined: quarantined)
        }
        if body.action.key == .approveSupplyChainException || body.action.key == .revokeSupplyChainException {
            return ActionResult(invitationID: nil, operatorID: nil, exceptionID: completed.id)
        }
        if case let .activateTrustedPublisher(id, _, _) = body.action {
            return ActionResult(invitationID: nil, operatorID: nil, registrationID: id)
        }
        let sessionStore = OperatorSessionStore(database: req.db, relyingPartyID: origin.relyingPartyID)
        let authorizePayment: @Sendable (any Database) async throws -> Bool = { tx in
            guard completed.proofExpiresAt > Date(),
                  let current = try await sessionStore.resolve(tokenHash: sessionHash, on: tx),
                  current.id == actor.id, current.roles.contains(.superadmin) else { return false }
            return completed.proofExpiresAt > Date()
        }
        if case .closePaymentCancellation = body.action {
            var status = OperatorPaymentCancellationService.Status.pending
            if let client = req.application.tossClient {
                do {
                    status = try await OperatorPaymentCancellationService.close(completed.id, actor: actor.id, database: req.db, client: client,
                        expiresAt: completed.proofExpiresAt, authorize: authorizePayment)
                } catch {
                    req.logger.warning("Operator payment cancellation closure requires reconciliation")
                }
            }
            return ActionResult(invitationID: nil, operatorID: nil, operationID: completed.id,
                                paymentCancellationStatus: status.rawValue)
        }
        if case .cancelPayment = body.action {
            var status = OperatorPaymentCancellationService.Status.pending
            if let client = req.application.tossClient {
                do {
                    status = try await OperatorPaymentCancellationService.resolve(completed.id, database: req.db, client: client) {
                        try await req.db.transaction { tx in try await authorizePayment(tx) }
                    }
                } catch {
                    req.logger.warning("Operator payment cancellation requires reconciliation")
                }
            }
            return ActionResult(invitationID: nil, operatorID: nil, operationID: completed.id,
                                paymentCancellationStatus: status.rawValue)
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
              account.state == .active, account.emailVerifiedAt != nil else { throw Abort(.notFound) }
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
