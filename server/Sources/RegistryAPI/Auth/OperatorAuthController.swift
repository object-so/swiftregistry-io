import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor
import WebAuthn

struct OperatorAuthController: RouteCollection {
    let origin: OperatorOrigin

    func boot(routes: any RoutesBuilder) throws {
        let auth = routes.grouped(AccountSecurityBoundary(), OperatorHostGuard(origin: origin))
            .grouped("api", "operator", "auth")
        auth.get("csrf", use: csrf)
        auth.post("passkey", "options", use: loginOptions)
        auth.post("passkey", use: login)
        auth.post("invitation", "verify", use: verifyInvitation)
        auth.post("invitation", "complete", use: completeInvitation)
        let authenticated = auth.grouped(OperatorSessionGuard(origin: origin))
        authenticated.get("me", use: me)
        authenticated.get("audit", use: listOperatorAudit)
        authenticated.post("release", use: lookupOperatorRelease)
        authenticated.get("trusted-publishers", ":registrationID", use: lookupTrustedPublisher)
        authenticated.get("supply-chain", "candidates", ":candidateID", use: lookupSupplyChainCandidate)
        authenticated.post("payment", use: lookupOperatorPayment)
        authenticated.post("payment", "reconcile", use: reconcileOperatorPayment)
        authenticated.post("logout", use: logout)
        authenticated.post("action", "options", use: actionOptions)
        authenticated.post("action", use: completeAction)
    }

    struct CSRF: Content { let token: String }
    struct RoleTarget: Codable, Sendable {
        let id: UUID
        let email: String
    }

    struct LoginResult: Content {
        let account: OperatorActor
        let allowedActions: [OperatorActionKey]
        let roleTargets: [RoleTarget]?

        init(account: OperatorActor, roleTargets: [RoleTarget]? = nil, trustedPublishingEnabled: Bool = false) {
            self.account = account
            allowedActions = OperatorActionKey.allCases.filter {
                $0.allowedRoles.contains(where: account.roles.contains) &&
                    ($0 != .activateTrustedPublisher || trustedPublishingEnabled)
            }
            self.roleTargets = roleTargets
        }
    }
    struct InvitationVerification: Content { let token: String }
    struct EnrollmentCompletion: Decodable {
        let accountID: UUID
        let name: String
        let credential: RegistrationCredential
    }

    func completeInvitation(_ req: Request) async throws -> HTTPStatus {
        try AuthController.requireJSON(req)
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        try OperatorCSRF.validate(req, hasher: tokens)
        let body = try req.content.decode(EnrollmentCompletion.self)
        let envelope = try req.content.decode(LoginEnvelope.self).credential
        let client = try JSONDecoder().decode(PasskeyController.ClientData.self,
            from: PasskeyController.decode(envelope.response.clientDataJSON))
        let production = req.application.environment == .production
        guard let binding = req.cookies[OperatorCookie.challengeName(production: production)]?.string else { throw Abort(.unauthorized) }
        do {
            let payload = try await OperatorChallengeStore(database: req.db, tokens: tokens)
                .consume(challenge: client.challenge, operatorID: body.accountID, purpose: .enrollment,
                         bindingHash: Self.bindingHash(binding, tokens: tokens))
            let context = try JSONDecoder().decode(OperatorEnrollmentContext.self, from: payload)
            guard context.version == 1, context.operatorID == body.accountID,
                  context.origin == origin.origin, context.relyingPartyID == origin.relyingPartyID,
                  context.expiresAt > Date() else { throw Abort(.unauthorized) }
            let id = PasskeyController.base64(try PasskeyController.decode(envelope.id))
            let manager = WebAuthnManager(configuration: .init(relyingPartyID: origin.relyingPartyID,
                relyingPartyName: "Swift Registry Operators", relyingPartyOrigin: origin.origin))
            let key = try await manager.finishRegistration(challenge: Array(PasskeyController.decode(client.challenge)),
                credentialCreationData: body.credential, requireUserVerification: true,
                confirmCredentialIDNotRegisteredYet: { _ in
                    try await OperatorPasskey.query(on: req.db).filter(\.$credentialID == id).first() == nil
                })
            try await req.db.transaction { tx in
                let sql = try await OperatorBootstrapStore.lock(on: tx)
                _ = try await sql.raw("SELECT id FROM operator_invitations WHERE id = \(bind: context.invitationID) FOR UPDATE").all()
                guard let currentInvite = try await OperatorInvitation.find(context.invitationID, on: tx) else { throw Abort(.unauthorized) }
                try await OperatorInvitationStore(database: tx, tokens: tokens, origin: origin).validateIssuer(currentInvite, on: tx)
                let local = try await OperatorLocalEnrollment.query(on: tx)
                    .filter(\.$invitation.$id == context.invitationID).first()
                if let local {
                    guard local.completedAt == nil, local.relyingPartyID == origin.relyingPartyID,
                          local.generation == context.localGeneration else { throw Abort(.unauthorized) }
                    try await OperatorBootstrapStore(database: tx, tokens: tokens, origin: origin)
                        .validateTarget(local.targetID, on: tx)
                }
                let recovering = local?.kind == .recovery && local?.targetID == body.accountID
                _ = try await sql.raw("SELECT id FROM operator_accounts WHERE id = \(bind: body.accountID) FOR UPDATE").all()
                guard let invite = try await OperatorInvitation.find(context.invitationID, on: tx),
                      invite.acceptedAt == nil, invite.cancelledAt == nil, invite.expiresAt > Date(), invite.role == context.role,
                      invite.$issuer.id == nil || invite.deliveryConfirmedAt.map({ $0 <= Date() }) == true,
                      let account = try await OperatorAccount.find(body.accountID, on: tx),
                      account.state == (recovering ? .active : .pending),
                      account.emailVerifiedAt != nil, account.email == invite.email else { throw Abort(.unauthorized) }
                if !recovering {
                    guard try await OperatorPasskey.query(on: tx).filter(\.$account.$id == body.accountID).count() == 0 else { throw Abort(.unauthorized) }
                }
                let validated = try OperatorAccount(email: account.email, name: body.name)
                let stored = OperatorPasskey()
                stored.$account.id = body.accountID; stored.credentialID = id; stored.relyingPartyID = origin.relyingPartyID
                stored.publicKey = Data(key.publicKey); stored.signCount = Int64(key.signCount)
                stored.name = "Passkey"; stored.createdAt = Date()
                try await stored.create(on: tx)
                if recovering {
                    try await OperatorPasskey.query(on: tx).filter(\.$account.$id == body.accountID)
                        .filter(\.$id != stored.requireID()).delete()
                    try await OperatorSession.query(on: tx).filter(\.$account.$id == body.accountID).delete()
                } else {
                    let grant = OperatorGrant()
                    grant.$account.id = body.accountID; grant.role = invite.role; grant.createdAt = Date()
                    try await grant.create(on: tx)
                }
                account.name = validated.name; account.state = .active; try await account.update(on: tx)
                invite.acceptedAt = Date(); try await invite.update(on: tx)
                if let local {
                    local.completedAt = Date()
                    try await local.update(on: tx)
                    if local.kind == .bootstrap {
                        try await sql.raw("UPDATE operator_bootstrap_state SET completed_at = CURRENT_TIMESTAMP WHERE id = 1 AND completed_at IS NULL").run()
                    }
                    if recovering {
                        // A completed recovery supersedes other outstanding recovery links for this operator.
                        try await sql.raw("""
                            UPDATE operator_invitations SET cancelled_at = CURRENT_TIMESTAMP
                            WHERE accepted_at IS NULL AND cancelled_at IS NULL
                              AND id IN (
                                  SELECT invitation_id FROM operator_local_enrollments
                                  WHERE kind = 'recovery' AND target_id = \(bind: body.accountID)
                              )
                            """).run()
                    }
                    try await Self.audit(actorID: body.accountID, subjectID: local.requireID(),
                        action: recovering ? "operator.recovery.completed" : "operator.bootstrap.completed", outcome: "success", on: tx)
                }
                try await OperatorChallenge.query(on: tx).filter(\.$account.$id == body.accountID).delete()
                try await Self.audit(actorID: body.accountID, action: "operator.invitation.accepted", outcome: "success", on: tx)
                guard context.expiresAt > Date(), invite.expiresAt > Date() else { throw Abort(.unauthorized) }
            }
        } catch {
            try await Self.audit(actorID: nil, action: "operator.enrollment.denied", outcome: "denied", on: req.db)
            throw Abort(.unauthorized)
        }
        return .created
    }
    struct EnrollmentOptions: Content {
        let accountID: UUID
        let options: PasskeyController.RegistrationOptions
    }

    func verifyInvitation(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        try OperatorCSRF.validate(req, hasher: tokens)
        let body = try req.content.decode(InvitationVerification.self)
        let binding = tokens.generate().plaintext
        let enrollment: OperatorInvitationStore.Enrollment
        do {
            enrollment = try await OperatorInvitationStore(database: req.db, tokens: tokens, origin: origin)
                .beginEnrollment(token: body.token, bindingHash: Self.bindingHash(binding, tokens: tokens))
        } catch {
            try await Self.audit(actorID: nil, action: "operator.invitation.denied", outcome: "denied", on: req.db)
            throw Abort(.unauthorized)
        }
        let options = PasskeyController.RegistrationOptions(challenge: enrollment.challenge,
            rp: .init(id: origin.relyingPartyID, name: "Swift Registry Operators"),
            user: .init(id: PasskeyController.base64(Data(enrollment.accountID.uuidString.utf8)),
                        name: enrollment.email, displayName: enrollment.email),
            pubKeyCredParams: [.init(type: "public-key", alg: -7), .init(type: "public-key", alg: -257)],
            timeout: 300_000, attestation: "none",
            authenticatorSelection: .init(residentKey: "required", userVerification: "required", requireResidentKey: true),
            excludeCredentials: [])
        let response = Response(status: .ok)
        try response.content.encode(EnrollmentOptions(accountID: enrollment.accountID, options: options))
        let production = req.application.environment == .production
        response.cookies[OperatorCookie.challengeName(production: production)] = .init(string: binding, maxAge: 300,
            path: "/", isSecure: production, isHTTPOnly: true, sameSite: .strict)
        return response
    }

    func me(_ req: Request) async throws -> LoginResult {
        guard let actor = req.operatorActor else { throw Abort(.unauthorized) }
        guard actor.roles.contains(OperatorActionKey.grantRole.requiredRole) ||
            actor.roles.contains(OperatorActionKey.revokeRole.requiredRole) else { return LoginResult(account: actor, trustedPublishingEnabled: req.application.trustedPublishingKeys != nil) }
        let targets = try await OperatorAccount.query(on: req.db)
            .filter(\.$state == .active).filter(\.$emailVerifiedAt != nil)
            .sort(\.$email).limit(100).all()
        return try LoginResult(account: actor, roleTargets: targets.map {
            try RoleTarget(id: $0.requireID(), email: $0.email)
        }, trustedPublishingEnabled: req.application.trustedPublishingKeys != nil)
    }

    func logout(_ req: Request) async throws -> Response {
        guard let actor = req.operatorActor, let tokens = req.application.tokenHasher else { throw Abort(.unauthorized) }
        let production = req.application.environment == .production
        guard let session = req.cookies[OperatorCookie.sessionName(production: production)]?.string else { throw Abort(.unauthorized) }
        try await req.db.transaction { tx in
            try await OperatorSessionStore(database: tx, relyingPartyID: origin.relyingPartyID).revoke(tokenHash: tokens.hash(session))
            try await Self.audit(actorID: actor.id, action: "operator.logout.succeeded", outcome: "success", on: tx)
        }
        let response = Response(status: .noContent)
        response.cookies[OperatorCookie.sessionName(production: production)] = OperatorCookie.value("", production: production, httpOnly: true, clear: true)
        response.cookies[OperatorCookie.csrfName(production: production)] = OperatorCookie.value("", production: production, httpOnly: false, clear: true)
        return response
    }

    func login(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        try OperatorCSRF.validate(req, hasher: tokens)
        let production = req.application.environment == .production
        let body = try req.content.decode(PasskeyController.Assertion.self)
        let envelope = try req.content.decode(LoginEnvelope.self).credential
        let client = try JSONDecoder().decode(PasskeyController.ClientData.self,
            from: PasskeyController.decode(envelope.response.clientDataJSON))
        guard let binding = req.cookies[OperatorCookie.challengeName(production: production)]?.string else {
            throw Abort(.unauthorized)
        }
        let generated = tokens.generate(), now = Date()
        let actor: OperatorActor
        do {
            let payload = try await OperatorChallengeStore(database: req.db, tokens: tokens)
                .consume(challenge: client.challenge, operatorID: nil, purpose: .login,
                         bindingHash: Self.bindingHash(binding, tokens: tokens), now: now)
            let context = try JSONDecoder().decode(OperatorLoginContext.self, from: payload)
            guard context.matches(origin, now: now) else { throw Abort(.unauthorized) }
            let credentialID = PasskeyController.base64(try PasskeyController.decode(envelope.id))
            guard let candidate = try await OperatorPasskey.query(on: req.db).filter(\.$credentialID == credentialID)
                .filter(\.$relyingPartyID == origin.relyingPartyID).first() else { throw Abort(.unauthorized) }
            let manager = WebAuthnManager(configuration: .init(relyingPartyID: origin.relyingPartyID,
                relyingPartyName: "Swift Registry Operators", relyingPartyOrigin: origin.origin))
            let challenge = Array(try PasskeyController.decode(client.challenge))
            actor = try await req.db.transaction { tx in
                guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
                _ = try await sql.raw("SELECT id FROM operator_accounts WHERE id = \(bind: candidate.$account.id) FOR UPDATE").all()
                guard let account = try await OperatorAccount.find(candidate.$account.id, on: tx),
                      account.state == .active, account.emailVerifiedAt != nil,
                      let key = try await OperatorPasskey.find(candidate.id, on: tx),
                      key.$account.id == candidate.$account.id, key.credentialID == credentialID,
                      key.relyingPartyID == origin.relyingPartyID, let count = UInt32(exactly: key.signCount) else { throw Abort(.unauthorized) }
                let grants = try await OperatorGrant.query(on: tx).filter(\.$account.$id == candidate.$account.id)
                    .filter(\.$revokedAt == nil).all()
                guard !grants.isEmpty else { throw Abort(.unauthorized) }
                let verified = try manager.finishAuthentication(credential: body.credential, expectedChallenge: challenge,
                    credentialPublicKey: Array(key.publicKey), credentialCurrentSignCount: count, requireUserVerification: true)
                key.signCount = Int64(verified.newSignCount); key.lastUsedAt = now
                try await key.update(on: tx)
                let session = OperatorSession()
                session.$account.id = candidate.$account.id; session.tokenHash = generated.hash
                session.authenticatedAt = now; session.expiresAt = now.addingTimeInterval(OperatorCookie.sessionTTL)
                session.idleExpiresAt = now.addingTimeInterval(OperatorCookie.idleTTL)
                try await session.create(on: tx)
                try await Self.audit(actorID: candidate.$account.id, action: "operator.login.succeeded", outcome: "success", on: tx)
                guard Date() < session.idleExpiresAt, context.matches(origin) else { throw Abort(.unauthorized) }
                return OperatorActor(id: candidate.$account.id, email: account.email, name: account.name,
                    roles: grants.map(\.role).sorted { $0.rawValue < $1.rawValue })
            }
        } catch {
            try await Self.audit(actorID: nil, action: "operator.login.denied", outcome: "denied", on: req.db)
            throw Abort(.unauthorized)
        }
        let response = Response(status: .ok)
        try response.content.encode(LoginResult(account: actor, trustedPublishingEnabled: req.application.trustedPublishingKeys != nil))
        response.cookies[OperatorCookie.sessionName(production: production)] = OperatorCookie.value(generated.plaintext, production: production, httpOnly: true)
        response.cookies[OperatorCookie.challengeName(production: production)] = .init(string: "", maxAge: 0,
            path: "/", isSecure: production, isHTTPOnly: true, sameSite: .strict)
        return response
    }

    private struct LoginEnvelope: Decodable { let credential: PasskeyController.ClientEnvelope }

    static func audit(actorID: UUID?, subjectID: UUID? = nil, action: String, outcome: String, on database: any Database) async throws {
        let event = OperatorAuditEvent()
        event.actorID = actorID; event.subjectID = subjectID
        event.action = action; event.outcome = outcome; event.createdAt = Date()
        try await event.create(on: database)
    }

    func csrf(_ req: Request) throws -> Response {
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        let production = req.application.environment == .production
        let session = req.cookies[OperatorCookie.sessionName(production: production)]?.string ?? ""
        let token = OperatorCSRF.token(hasher: tokens, session: session)
        let response = Response(status: .ok)
        try response.content.encode(CSRF(token: token))
        response.cookies[OperatorCookie.csrfName(production: production)] = OperatorCookie.value(token, production: production, httpOnly: false)
        return response
    }

    func loginOptions(_ req: Request) async throws -> Response {
        try AuthController.requireJSON(req)
        guard let tokens = req.application.tokenHasher else { throw Abort(.serviceUnavailable) }
        try OperatorCSRF.validate(req, hasher: tokens)
        let now = Date(), binding = tokens.generate().plaintext
        let context = OperatorLoginContext(origin: origin, now: now)
        let payload = try JSONEncoder().encode(context)
        let challenge = try await OperatorChallengeStore(database: req.db, tokens: tokens)
            .issue(operatorID: nil, purpose: .login, bindingHash: Self.bindingHash(binding, tokens: tokens),
                   context: payload, now: now, expiresAt: context.expiresAt)
        let response = Response(status: .ok)
        try response.content.encode(PasskeyController.AuthenticationOptions(challenge: challenge,
            rpId: origin.relyingPartyID, timeout: 300_000, userVerification: "required"))
        let production = req.application.environment == .production
        response.cookies[OperatorCookie.challengeName(production: production)] = .init(string: binding,
            maxAge: 300, path: "/", isSecure: production, isHTTPOnly: true, sameSite: .strict)
        return response
    }

    static func bindingHash(_ binding: String, tokens: TokenHasher) -> String {
        tokens.hash("swiftregistry.operator.browser:" + binding)
    }
}
