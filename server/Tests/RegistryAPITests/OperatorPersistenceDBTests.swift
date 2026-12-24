import Fluent
import Crypto
import FluentPostgresDriver
import Foundation
@testable import RegistryAPI
import RegistryCore
import SQLKit
import Vapor
import XCTest
import XCTVapor

class OperatorDBTestCase: XCTestCase {
    func installOperatorRoutes(_ app: Application) throws -> (TokenHasher, OperatorOrigin) {
        let tokens = try TokenHasher(pepper: "operator-route-fixture")
        let origin = try OperatorOrigin("https://admin.example.com", production: false)
        app.tokenHasher = tokens
        RegistryRouting.installProblemRenderer(app)
        try app.register(collection: OperatorAuthController(origin: origin))
        return (tokens, origin)
    }

    func login(_ app: Application, tokens: TokenHasher, origin: OperatorOrigin, role: OperatorRole,
               additional: [OperatorRole] = [], binding: String? = nil) async throws
        -> (id: UUID, headers: HTTPHeaders, session: OperatorSession, grant: OperatorGrant, plaintext: String) {
        let (account, session, grant, _) = try await seedSession(app, now: Date(), email: "\(UUID())@external.example",
            role: role, additionalRoles: additional)
        let token = tokens.generate()
        session.tokenHash = token.hash
        try await session.update(on: app.db)
        let headers = operatorHeaders(tokens, origin: origin, binding: binding, session: token.plaintext, actorID: account.id)
        return try (account.requireID(), headers, session, grant, token.plaintext)
    }

    func events(_ app: Application, _ action: String) async throws -> [OperatorAuditEvent] {
        try await OperatorAuditEvent.query(on: app.db).filter(\.$action == action).all()
    }

    func operatorHeaders(_ tokens: TokenHasher, origin: OperatorOrigin, binding: String? = nil, session: String = "", actorID: UUID? = nil) -> HTTPHeaders {
        let csrf = OperatorCSRF.token(hasher: tokens, session: session)
        var cookie = "swr_operator_csrf=\(csrf)"
        if let binding { cookie += "; swr_operator_challenge=\(binding)" }
        if !session.isEmpty { cookie += "; swr_operator_session=\(session)" }
        var headers: HTTPHeaders = ["Host": origin.authority, "Origin": origin.origin, "X-CSRF-Token": csrf, "Cookie": cookie]
        if let actorID { headers.add(name: "X-Operator-Account-ID", value: actorID.uuidString) }
        return headers
    }

    func seedSession(_ app: Application, now: Date, email: String = "operator@external.example",
                     role: OperatorRole = .support, additionalRoles: [OperatorRole] = []) async throws -> (OperatorAccount, OperatorSession, OperatorGrant, OperatorPasskey) {
        let account = try OperatorAccount(email: email, name: "Operator")
        account.emailVerifiedAt = now.addingTimeInterval(-1200)
        account.state = .active
        try await account.create(on: app.db)
        let accountID = try account.requireID()
        let grant = OperatorGrant()
        grant.$account.id = accountID; grant.role = role; grant.createdAt = now
        try await grant.create(on: app.db)
        for additionalRole in additionalRoles {
            let additionalGrant = OperatorGrant()
            additionalGrant.$account.id = accountID
            additionalGrant.role = additionalRole
            additionalGrant.createdAt = now
            try await additionalGrant.create(on: app.db)
        }
        let key = OperatorPasskey()
        key.$account.id = accountID; key.credentialID = "synthetic-store-key-" + accountID.uuidString
        key.relyingPartyID = "admin.example.com"; key.publicKey = Data([1]); key.signCount = 0
        key.name = "Fixture"; key.createdAt = now
        try await key.create(on: app.db)
        let session = OperatorSession()
        session.$account.id = accountID; session.tokenHash = SourceArchiveChecksum.sha256Hex(Array(accountID.uuidString.utf8))
        session.authenticatedAt = now.addingTimeInterval(-1200)
        session.expiresAt = now.addingTimeInterval(3600); session.idleExpiresAt = now.addingTimeInterval(60)
        try await session.create(on: app.db)
        return (account, session, grant, key)
    }

    /// A superadmin whose stored passkey can sign real action assertions.
    func signingOperator(_ app: Application, tokens: TokenHasher) async throws
        -> (id: UUID, grant: OperatorGrant, passkey: OperatorPasskey, session: OperatorSession,
            key: P256.Signing.PrivateKey, credentialID: Data, plaintext: String) {
        let (account, _, grant, passkey) = try await seedSession(app, now: Date(), email: "\(UUID())@external.example", role: .superadmin)
        let actor = try account.requireID()
        let key = P256.Signing.PrivateKey()
        let credentialID = Data(UUID().uuidString.utf8)
        let publicKey = key.publicKey.x963Representation
        passkey.credentialID = PasskeyController.base64(credentialID)
        passkey.publicKey = Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
            + publicKey.subdata(in: 1..<33) + Data([0x22, 0x58, 0x20]) + publicKey.subdata(in: 33..<65)
        try await passkey.update(on: app.db)
        // Replacing the seed key invalidates its session. Sign with the installed key in a fresh session.
        let token = tokens.generate()
        let session = OperatorSession()
        session.$account.id = actor
        session.tokenHash = token.hash
        session.authenticatedAt = Date()
        session.expiresAt = Date().addingTimeInterval(3600)
        session.idleExpiresAt = Date().addingTimeInterval(600)
        try await session.create(on: app.db)
        return (actor, grant, passkey, session, key, credentialID, token.plaintext)
    }

    func withDB(includeReleases: Bool = false, _ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Operator persistence requires disposable PostgreSQL.")
        }
        let app = try await Application.make(.testing)
        do {
            try app.databases.use(.postgres(url: url), as: .psql)
            if includeReleases {
                app.migrations.add(CreateBootstrap())
                app.migrations.add(RegistryPersistence.migrations())
            } else {
                app.migrations.add(CreateUser())
                app.migrations.add(AddPasswordHashToUser())
                app.migrations.add(CreateSession())
                app.migrations.add(CreateOperatorAccounts())
                app.migrations.add(CreateOperatorBootstrap())
                app.migrations.add(AddOperatorAuditReason())
            }
            try await app.autoMigrate()
            try await body(app)
            // Reverting narrows the token scope check, so leftover tokens would block it.
            if includeReleases { try await Token.query(on: app.db).delete() }
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            if includeReleases { try? await Token.query(on: app.db).delete() }
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
    }

    struct ActionBody: Content {
        let action: OperatorSensitiveAction
        let locale: String
        let credential: PasskeyRealmFixture.Payload.Credential
    }

    func actionChallenge(_ app: Application, tokens: TokenHasher, origin: OperatorOrigin,
                         session: String, actorID: UUID, action: OperatorSensitiveAction) async throws -> (String, String) {
        var challenge: String?, binding: String?
        try await app.test(.POST, "api/operator/auth/action/options",
            headers: operatorHeaders(tokens, origin: origin, session: session, actorID: actorID),
            beforeRequest: { try $0.content.encode(action, as: .json) }, afterResponse: { response async throws in
                XCTAssertEqual(response.status, .ok)
                challenge = try response.content.decode(PasskeyController.AuthenticationOptions.self).challenge
                binding = self.cookie(response, name: "swr_operator_challenge")
            })
        return try (XCTUnwrap(challenge), XCTUnwrap(binding))
    }

    fileprivate func cookie(_ response: XCTHTTPResponse, name: String) -> String? {
        response.headers[.setCookie].first { $0.hasPrefix(name + "=") }?
            .split(separator: ";").first.map { String($0.dropFirst(name.count + 1)) }
    }

    func finishSupplyChainAction(_ app: Application, action: OperatorSensitiveAction, challenge: (String, String),
        tokens: TokenHasher, origin: OperatorOrigin, actor: UUID, session: String, key: P256.Signing.PrivateKey,
        credentialID: Data, counter: UInt32, expected: HTTPResponseStatus) async throws -> UUID? {
        let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: challenge.0,
            origin: XCTUnwrap(URL(string: origin.origin)), counter: counter)
        let headers = operatorHeaders(tokens, origin: origin, binding: challenge.1, session: session, actorID: actor)
        var exception: UUID?
        try await app.test(.POST, "api/operator/auth/action", headers: headers,
            beforeRequest: { try $0.content.encode(ActionBody(action: action, locale: "ko", credential: assertion.credential)) },
            afterResponse: { response async throws in
                XCTAssertEqual(response.status, expected)
                if response.status == .ok {
                    exception = try response.content.decode(OperatorAuthController.ActionResult.self).exceptionID
                }
            })
        return exception
    }
}

final class OperatorPersistenceDBTests: OperatorDBTestCase {
    private func verifyCompletionRequiresUserVerification(_ app: Application, tokens: TokenHasher, origin: OperatorOrigin,
        actor: UUID, session: String, key: P256.Signing.PrivateKey, credentialID: Data) async throws {
        let action = OperatorSensitiveAction.exportAudit(reason: "Review")
        let proof = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: action)
        let headers = operatorHeaders(tokens, origin: origin, binding: proof.1, session: session, actorID: actor)
        let stored = try await OperatorPasskey.query(on: app.db).filter(\.$account.$id == actor).first()
        let passkey = try XCTUnwrap(stored)
        let counter = try XCTUnwrap(UInt32(exactly: passkey.signCount + 1))
        let denied = try await events(app, "operator.action.denied").count
        let exports = try await events(app, "operator.audit.export").count
        let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: credentialID, challenge: proof.0,
            origin: XCTUnwrap(URL(string: origin.origin)), counter: counter, flags: 0x01)
        try await app.test(.POST, "api/operator/auth/action", headers: headers,
            beforeRequest: { try $0.content.encode(ActionBody(action: action, locale: "ko", credential: assertion.credential)) },
            afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
        let failures = try await events(app, "operator.action.denied").count
        let successes = try await events(app, "operator.audit.export").count
        let remaining = try await OperatorChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(proof.0)).count()
        let saved = try await OperatorPasskey.find(passkey.id, on: app.db)
        XCTAssertEqual(failures, denied + 1)
        XCTAssertEqual(successes, exports)
        XCTAssertEqual(saved?.signCount, passkey.signCount)
        XCTAssertEqual(remaining, 0)
        _ = try await finishSupplyChainAction(app, action: action, challenge: proof, tokens: tokens, origin: origin,
            actor: actor, session: session, key: key, credentialID: credentialID, counter: counter, expected: .unauthorized)
    }


    private struct EnrollmentBody: Content {
        let accountID: UUID
        let name: String
        let credential: PasskeyRealmFixture.Payload.Credential
    }

    private actor OperatorMailFixture: MailSending {
        let database: any Database
        let tokens: TokenHasher
        let origin: OperatorOrigin
        let transport: (any MailSending)?
        var messages: [String] = []
        var fails = false
        var observedCommitted = false
        var rejectedBeforeConfirmation = false
        var transportCalls = 0
        init(database: any Database, tokens: TokenHasher, origin: OperatorOrigin, transport: (any MailSending)? = nil) {
            self.database = database; self.tokens = tokens; self.origin = origin; self.transport = transport
        }
        func setFailure() { fails = true }
        func send(to: String, subject: String, text: String) async throws {
            if fails { throw MailMessageError.unavailable }
            let invitations = try await OperatorInvitation.query(on: database).filter(\.$email == to).count()
            let audits = try await OperatorAuditEvent.query(on: database).filter(\.$action == "operator.invitation.created").count()
            guard invitations > 0, audits > 0 else { throw MailMessageError.unavailable }
            observedCommitted = true
            guard let address = text.components(separatedBy: "\n\n").last, let url = URL(string: address),
                  let fragment = url.fragment, fragment.hasPrefix("token=") else { throw MailMessageError.invalidMessage }
            do {
                _ = try await OperatorInvitationStore(database: database, tokens: tokens, origin: origin)
                    .beginEnrollment(token: String(fragment.dropFirst(6)), bindingHash: tokens.generate().hash)
            } catch OperatorInvitationStore.Failure.invalid {
                rejectedBeforeConfirmation = true
            }
            if let transport {
                try await transport.send(to: to, subject: subject, text: text)
                transportCalls += 1
            }
            messages.append(text)
        }
    }

    func testSoftwareAuthenticatorEnrollsLogsInAndLogsOutOnlyOperatorSession() async throws {
        try await withDB(includeReleases: true) { app in
            let tokens = try TokenHasher(pepper: "operator-real-signature-fixture"), now = Date()
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens; RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            let (_, inviteToken) = try await self.invitation(app, tokens: tokens, email: "signed@external.example", now: now)
            var enrollment: OperatorAuthController.EnrollmentOptions?, binding: String?
            try await app.test(.POST, "api/operator/auth/invitation/verify", headers: self.operatorHeaders(tokens, origin: origin),
                beforeRequest: { try $0.content.encode(OperatorAuthController.InvitationVerification(token: inviteToken)) },
                afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    enrollment = try response.content.decode(OperatorAuthController.EnrollmentOptions.self)
                    binding = self.cookie(response, name: "swr_operator_challenge")
                })
            let options = try XCTUnwrap(enrollment), browser = try XCTUnwrap(binding)
            XCTAssertEqual(options.options.authenticatorSelection.userVerification, "required")
            let key = P256.Signing.PrivateKey(), id = Data("operator-software-key".utf8)
            let registration = try PasskeyRealmFixture.registration(key: key, credentialID: id,
                challenge: options.options.challenge, origin: XCTUnwrap(URL(string: origin.origin)))
            try await app.test(.POST, "api/operator/auth/invitation/complete",
                headers: self.operatorHeaders(tokens, origin: origin, binding: browser),
                beforeRequest: { try $0.content.encode(EnrollmentBody(accountID: options.accountID, name: "Signed Operator", credential: registration.credential)) },
                afterResponse: { response async in
                    XCTAssertEqual(response.status, .created)
                    XCTAssertNil(self.cookie(response, name: "swr_operator_session"))
                })
            let activated = try await OperatorAccount.find(options.accountID, on: app.db)
            XCTAssertEqual(activated?.state, .active)
            let existingGrant = try await OperatorGrant.query(on: app.db).first()
            let grant = try XCTUnwrap(existingGrant)
            grant.role = .superadmin; try await grant.update(on: app.db)
            var loginOptions: PasskeyController.AuthenticationOptions?, loginBinding: String?
            try await app.test(.POST, "api/operator/auth/passkey/options", headers: self.operatorHeaders(tokens, origin: origin),
                beforeRequest: { try $0.content.encode([String: String]()) }, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    loginOptions = try response.content.decode(PasskeyController.AuthenticationOptions.self)
                    loginBinding = self.cookie(response, name: "swr_operator_challenge")
                })
            let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: XCTUnwrap(loginOptions).challenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 1)
            var session: String?
            try await app.test(.POST, "api/operator/auth/passkey",
                headers: self.operatorHeaders(tokens, origin: origin, binding: XCTUnwrap(loginBinding)),
                beforeRequest: { try $0.content.encode(assertion) }, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    XCTAssertEqual(try response.content.decode(OperatorAuthController.LoginResult.self).account.id, options.accountID)
                    session = self.cookie(response, name: "swr_operator_session")
                    XCTAssertNil(self.cookie(response, name: SessionCookie.name))
                })
            let current = try XCTUnwrap(session), headers = self.operatorHeaders(tokens, origin: origin, session: current, actorID: options.accountID)
            try await app.test(.GET, "api/operator/auth/me", headers: headers,
                afterResponse: { response async in XCTAssertEqual(response.status, .ok) })
            let smtpEnabled = ProcessInfo.processInfo.environment["RUN_OPERATOR_SMTP_INTEGRATION_TESTS"] == "1"
            let smtpSettings: SMTPSettings?
            let transport: (any MailSending)?
            if smtpEnabled {
                let settings = try SMTPSettings.resolved()
                guard settings.host == "127.0.0.1", settings.port == 1025,
                      ProcessInfo.processInfo.environment["MAILPIT_TEST_URL"] == "http://127.0.0.1:8025" else {
                    return XCTFail("Use the owned loopback SMTP fixture with isolated container trust")
                }
                smtpSettings = settings
                transport = SMTPMailSender(settings: settings, from: "operator@example.test", group: app.eventLoopGroup)
            } else { smtpSettings = nil; transport = nil }
            let mail = OperatorMailFixture(database: app.db, tokens: tokens, origin: origin, transport: transport)
            app.invitationMailSender = mail
            let inviteAction = OperatorSensitiveAction.invite(email: "invited@external.example", role: .auditor)
            let (actionChallenge, actionBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: inviteAction)
            let actionAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: actionChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 2)
            var issuedID: UUID?
            try await app.test(.POST, "api/operator/auth/action",
                headers: self.operatorHeaders(tokens, origin: origin, binding: actionBinding, session: current, actorID: options.accountID),
                beforeRequest: { try $0.content.encode(ActionBody(action: inviteAction, locale: "ko", credential: actionAssertion.credential)) },
                afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    issuedID = try response.content.decode(OperatorAuthController.ActionResult.self).invitationID
                })
            let issued = try XCTUnwrap(issuedID)
            let storedInvitation = try await OperatorInvitation.find(issued, on: app.db)
            let invitation = try XCTUnwrap(storedInvitation)
            XCTAssertEqual(invitation.email, "invited@external.example"); XCTAssertEqual(invitation.role, .auditor)
            XCTAssertEqual(invitation.$issuer.id, options.accountID)
            XCTAssertNotNil(invitation.deliveryConfirmedAt)
            try await app.test(.POST, "api/operator/auth/action",
                headers: self.operatorHeaders(tokens, origin: origin, binding: actionBinding, session: current, actorID: options.accountID),
                beforeRequest: { try $0.content.encode(ActionBody(action: inviteAction, locale: "ko", credential: actionAssertion.credential)) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            let messages = await mail.messages
            XCTAssertEqual(messages.count, 1)
            let observedCommitted = await mail.observedCommitted
            XCTAssertTrue(observedCommitted)
            let rejectedBeforeConfirmation = await mail.rejectedBeforeConfirmation
            XCTAssertTrue(rejectedBeforeConfirmation)
            let messageURL = try XCTUnwrap(URL(string: XCTUnwrap(messages.first?.components(separatedBy: "\n\n").last)))
            XCTAssertNil(URLComponents(url: messageURL, resolvingAgainstBaseURL: false)?.query)
            XCTAssertEqual(messageURL.host, "admin.example.com")
            let sentToken = String(try XCTUnwrap(messageURL.fragment).dropFirst("token=".count))
            XCTAssertEqual(tokens.hash(sentToken), invitation.tokenHash)
            if let smtpSettings {
                struct Address: Content { let Address: String }
                struct Message: Content { let Text: String; let To: [Address] }
                let received = try await app.client.get("http://127.0.0.1:8025/api/v1/message/latest")
                XCTAssertEqual(received.status, .ok)
                let captured = try received.content.decode(Message.self)
                XCTAssertTrue(captured.To.contains { $0.Address == invitation.email })
                XCTAssertTrue(captured.Text.contains(messageURL.absoluteString))
                let transportCalls = await mail.transportCalls
                XCTAssertEqual(transportCalls, 1)
                let wrongHost = SMTPSettings(host: "127.0.0.2", port: smtpSettings.port, tls: smtpSettings.tls,
                    username: smtpSettings.username, password: smtpSettings.password)
                do {
                    try await SMTPMailSender(settings: wrongHost, from: "operator@example.test", group: app.eventLoopGroup)
                        .send(to: "rejected@example.test", subject: "Wrong-host fixture", text: "Must not be delivered")
                    XCTFail("SMTP accepted a certificate for a different host")
                } catch MailMessageError.unavailable {}
                app.logger.notice("Operator SMTP invitation fixture verified")
            }
            let targetBrowser = tokens.generate().plaintext
            let targetEnrollment = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                .beginEnrollment(token: sentToken, bindingHash: OperatorAuthController.bindingHash(targetBrowser, tokens: tokens))
            let targetRegistration = try PasskeyRealmFixture.registration(key: P256.Signing.PrivateKey(),
                credentialID: Data("cancelled-target-key".utf8), challenge: targetEnrollment.challenge,
                origin: XCTUnwrap(URL(string: origin.origin)))
            let (tamperChallenge, tamperBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: inviteAction)
            let tamperAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: tamperChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 3)
            try await app.test(.POST, "api/operator/auth/action",
                headers: self.operatorHeaders(tokens, origin: origin, binding: tamperBinding, session: current, actorID: options.accountID),
                beforeRequest: { try $0.content.encode(ActionBody(action: .invite(email: "other@external.example", role: .superadmin),
                    locale: "en", credential: tamperAssertion.credential)) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            let cancelAction = OperatorSensitiveAction.cancelInvitation(issued)
            let (cancelChallenge, cancelBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: cancelAction)
            let cancelAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: cancelChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 3)
            try await app.test(.POST, "api/operator/auth/action",
                headers: self.operatorHeaders(tokens, origin: origin, binding: cancelBinding, session: current, actorID: options.accountID),
                beforeRequest: { try $0.content.encode(ActionBody(action: cancelAction, locale: "ja", credential: cancelAssertion.credential)) },
                afterResponse: { response async in XCTAssertEqual(response.status, .ok) })
            let cancelled = try await OperatorInvitation.find(issued, on: app.db)
            XCTAssertNotNil(cancelled?.cancelledAt)
            try await app.test(.POST, "api/operator/auth/invitation/complete",
                headers: self.operatorHeaders(tokens, origin: origin, binding: targetBrowser),
                beforeRequest: { try $0.content.encode(EnrollmentBody(accountID: targetEnrollment.accountID,
                    name: "Cancelled Target", credential: targetRegistration.credential)) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            let targetKeys = try await OperatorPasskey.query(on: app.db).filter(\.$account.$id == targetEnrollment.accountID).count()
            let targetGrants = try await OperatorGrant.query(on: app.db).filter(\.$account.$id == targetEnrollment.accountID).count()
            XCTAssertEqual(targetKeys, 0); XCTAssertEqual(targetGrants, 0)
            do {
                _ = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                    .beginEnrollment(token: sentToken, bindingHash: tokens.generate().hash)
                XCTFail("Cancelled invitation was usable")
            } catch {}
            await mail.setFailure()
            let (failedChallenge, failedBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: inviteAction)
            let failedAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: failedChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 4)
            try await app.test(.POST, "api/operator/auth/action",
                headers: self.operatorHeaders(tokens, origin: origin, binding: failedBinding, session: current, actorID: options.accountID),
                beforeRequest: { try $0.content.encode(ActionBody(action: inviteAction, locale: "en", credential: failedAssertion.credential)) },
                afterResponse: { response async in XCTAssertEqual(response.status, .serviceUnavailable) })
            let outstanding = try await OperatorInvitation.query(on: app.db).filter(\.$issuer.$id == options.accountID)
                .filter(\.$cancelledAt == nil).filter(\.$acceptedAt == nil).count()
            XCTAssertEqual(outstanding, 0)
            let (roleTarget, targetSession, _, _) = try await self.seedSession(app, now: Date(), email: "role-target@external.example")
            let roleTargetID = try roleTarget.requireID()
            let reason = "Approved fixture rotation"
            let grantRole = OperatorSensitiveAction.changeRole(operatorID: roleTargetID, role: .auditor, grant: true, reason: reason)
            let (grantChallenge, grantBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: grantRole)
            let grantAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: grantChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 5)
            try await app.test(.POST, "api/operator/auth/action",
                headers: self.operatorHeaders(tokens, origin: origin, binding: grantBinding, session: current, actorID: options.accountID),
                beforeRequest: { try $0.content.encode(ActionBody(action: grantRole, locale: "ko", credential: grantAssertion.credential)) },
                afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    let receipt = try response.content.decode(OperatorAuthController.ActionResult.self)
                    XCTAssertEqual(receipt.operatorID, roleTargetID)
                    XCTAssertNil(receipt.invitationID)
                })
            let targetGrant = try await OperatorGrant.query(on: app.db).filter(\.$account.$id == roleTargetID)
                .filter(\.$role == .auditor).filter(\.$revokedAt == nil).first()
            XCTAssertNotNil(targetGrant)
            let savedTargetSession = try await OperatorSession.query(on: app.db)
                .filter(\.$tokenHash == targetSession.tokenHash).first()
            XCTAssertNotNil(savedTargetSession?.revokedAt)
            let grantAudit = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == roleTargetID)
                .filter(\.$action == "operator.role.auditor.granted").first()
            XCTAssertEqual(grantAudit?.actorID, options.accountID)
            XCTAssertEqual(grantAudit?.reason, reason)
            let export = OperatorSensitiveAction.exportAudit(reason: "Review this incident")
            let (exportChallenge, exportBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: export)
            let exportAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: exportChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 6)
            let exportHeaders = self.operatorHeaders(tokens, origin: origin, binding: exportBinding,
                                                      session: current, actorID: options.accountID)
            let exportBody = ActionBody(action: export, locale: "ko", credential: exportAssertion.credential)
            try await app.test(.POST, "api/operator/auth/action", headers: exportHeaders,
                beforeRequest: { try $0.content.encode(exportBody) }, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    let receipt = try response.content.decode(OperatorAuthController.ActionResult.self)
                    XCTAssertNotNil(receipt.operationID)
                    XCTAssertTrue(try XCTUnwrap(receipt.auditExport).contains { $0.action == "operator.role.auditor.granted" })
                    XCTAssertFalse(response.body.string.contains(reason))
                })
            try await app.test(.POST, "api/operator/auth/action", headers: exportHeaders,
                beforeRequest: { try $0.content.encode(exportBody) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            let exports = try await OperatorAuditEvent.query(on: app.db).filter(\.$action == "operator.audit.export").count()
            XCTAssertEqual(exports, 1)
            try await self.verifyCompletionRequiresUserVerification(app, tokens: tokens, origin: origin,
                actor: options.accountID, session: current, key: key, credentialID: id)
            let organization = try Organization(name: "Quarantine fixture", slug: "quarantine-fixture")
            try await organization.create(on: app.db)
            let scope = try PackageScope(organizationID: organization.requireID(), scope: Scope("fixture"))
            try await scope.create(on: app.db)
            let package = try Package(scopeID: scope.requireID(), name: PackageName("quarantine"), visibility: .public)
            try await package.create(on: app.db)
            let release = try Release(packageID: package.requireID(), version: SemanticVersion("1.0.0"))
            try await release.create(on: app.db)
            let releaseID = try release.requireID()
            let query = FluentPackageQuery(database: app.db)
            for (quarantined, counter): (Bool, UInt32) in [(true, 7), (false, 8)] {
                let reason = quarantined ? "Investigating release" : "Release cleared"
                let action = OperatorSensitiveAction.releaseQuarantine(releaseID: releaseID, quarantined: quarantined, reason: reason)
                let (challenge, binding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                    session: current, actorID: options.accountID, action: action)
                let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                    challenge: challenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: counter)
                try await app.test(.POST, "api/operator/auth/action",
                    headers: self.operatorHeaders(tokens, origin: origin, binding: binding, session: current, actorID: options.accountID),
                    beforeRequest: { try $0.content.encode(ActionBody(action: action, locale: "ko", credential: assertion.credential)) },
                    afterResponse: { response async throws in
                        XCTAssertEqual(response.status, .ok)
                        let result = try response.content.decode(OperatorAuthController.ActionResult.self)
                        XCTAssertEqual(result.releaseID, releaseID)
                        XCTAssertEqual(result.quarantined, quarantined)
                    })
                let audit = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == releaseID)
                    .filter(\.$action == (quarantined ? "operator.release.quarantined" : "operator.release.restored")).first()
                XCTAssertEqual(audit?.actorID, options.accountID)
                XCTAssertEqual(audit?.reason, reason)
                let visible = try await query.listReleases(scope: "fixture", name: "quarantine", authorization: .anonymous)
                XCTAssertEqual(visible.releases.count, quarantined ? 0 : 1)
                try await app.test(.POST, "api/operator/auth/release", headers: headers,
                    beforeRequest: { try $0.content.encode(["scope": "fixture", "name": "quarantine", "version": "1.0.0"]) },
                    afterResponse: { response async throws in
                        XCTAssertEqual(response.status, .ok)
                        let target = try response.content.decode(OperatorAuthController.OperatorRelease.self)
                        XCTAssertEqual(target.releaseID, releaseID)
                        XCTAssertEqual(target.quarantined, quarantined)
                    })
            }
            let registrationID = UUID()
            let registrationPath = "api/operator/auth/trusted-publishers/\(registrationID)"
            let policy = GitHubTrustedPublishing(audience: "https://registry.example.com/\(registrationID)",
                subject: "repo:fixture/release:ref:refs/tags/v1.2.3", repositoryID: "123", repositoryOwnerID: "456",
                workflowRef: "fixture/release/.github/workflows/release.yml@refs/tags/v1.2.3", ref: "refs/tags/v1.2.3",
                refType: "tag", event: "push", environment: nil, runnerEnvironment: "self-hosted", reusableWorkflow: nil)
            let policyJSON = String(decoding: try JSONEncoder().encode(policy), as: UTF8.self)
            let sql = try PublishJobs.sql(app.db)
            let organizationID = try organization.requireID(), packageID = try package.requireID()
            let pending = try await sql.raw("""
                INSERT INTO trusted_publisher_registrations (id, organization_id, package_id, policy_json, disabled_at)
                VALUES (\(bind: registrationID), \(bind: organizationID), \(bind: packageID), \(bind: policyJSON), now())
                RETURNING epoch
                """).first()
            let epoch = try XCTUnwrap(pending).decode(column: "epoch", as: UUID.self)
            let approval = OperatorSensitiveAction.activateTrustedPublisher(registrationID: registrationID, epoch: epoch,
                reason: "Reviewed workflow provenance")
            try await app.test(.GET, registrationPath, headers: headers) { response async in
                XCTAssertEqual(response.status, .notFound)
            }
            try await app.test(.POST, "api/operator/auth/action/options", headers: headers,
                beforeRequest: { try $0.content.encode(approval, as: .json) }, afterResponse: { response async in
                    XCTAssertEqual(response.status, .notFound)
                })
            configureTrustedPublishing(app, enabled: true, noOutbound: false)
            try await app.test(.GET, registrationPath, headers: headers) { response async throws in
                struct Review: Decodable { let epoch: UUID; let policy: GitHubTrustedPublishing }
                XCTAssertEqual(response.status, .ok)
                XCTAssertEqual(response.headers.first(name: .cacheControl), "private, no-store")
                let review = try response.content.decode(Review.self)
                XCTAssertEqual(review.epoch, epoch)
                XCTAssertEqual(review.policy.repositoryID, policy.repositoryID)
            }
            let other = try Organization(name: "Other publisher", slug: "other-publisher")
            try await other.create(on: app.db)
            let mismatchedID = UUID(), otherID = try other.requireID()
            let mismatched = try await sql.raw("""
                INSERT INTO trusted_publisher_registrations (id, organization_id, package_id, policy_json, disabled_at)
                VALUES (\(bind: mismatchedID), \(bind: otherID), \(bind: packageID), \(bind: policyJSON), now())
                RETURNING epoch
                """).first()
            let mismatchedEpoch = try XCTUnwrap(mismatched).decode(column: "epoch", as: UUID.self)
            do {
                try await OperatorAuthController.activateTrustedPublisher(mismatchedID, epoch: mismatchedEpoch, on: sql)
                XCTFail("Registration activated for a package owned by another organization")
            } catch let error as Abort {
                XCTAssertEqual(error.status, .conflict)
            }
            let disabled = try await sql.raw("""
                SELECT id FROM trusted_publisher_registrations WHERE id = \(bind: mismatchedID) AND disabled_at IS NOT NULL
                """).first()
            XCTAssertNotNil(disabled)
            let (approvalChallenge, approvalBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: approval)
            let approvalAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: approvalChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 9)
            let approvalHeaders = self.operatorHeaders(tokens, origin: origin, binding: approvalBinding,
                session: current, actorID: options.accountID)
            try await app.test(.POST, "api/operator/auth/action", headers: approvalHeaders,
                beforeRequest: { try $0.content.encode(ActionBody(action: approval, locale: "ko", credential: approvalAssertion.credential)) },
                afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    XCTAssertEqual(try response.content.decode(OperatorAuthController.ActionResult.self).registrationID, registrationID)
                })
            let activationAudit = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == registrationID)
                .filter(\.$action == "operator.trusted-publisher.activated").first()
            XCTAssertEqual(activationAudit?.actorID, options.accountID)
            XCTAssertEqual(activationAudit?.reason, "Reviewed workflow provenance")
            try await app.test(.GET, registrationPath, headers: headers) { response async in
                XCTAssertEqual(response.status, .notFound)
            }
            try await self.runSupplyChainExceptionFixture(app, package: packageID, tokens: tokens, origin: origin,
                actor: options.accountID, session: current, key: key, credentialID: id)
            try await self.verifyCancellationOutcomes(app, org: organizationID, tokens: tokens, origin: origin,
                actor: options.accountID, session: current, key: key, credentialID: id)
            try await self.verifySubmissionReauthorization(app, org: organizationID, tokens: tokens, origin: origin,
                actor: options.accountID, session: current, key: key, credentialID: id)
            let (pendingChallenge, pendingBinding) = try await self.actionChallenge(app, tokens: tokens, origin: origin,
                session: current, actorID: options.accountID, action: export)
            let pendingAssertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id,
                challenge: pendingChallenge, origin: XCTUnwrap(URL(string: origin.origin)), counter: 21)
            try await app.test(.POST, "api/operator/auth/logout", headers: headers,
                afterResponse: { response async in XCTAssertEqual(response.status, .noContent) })
            try await app.test(.POST, "api/operator/auth/action",
                headers: self.operatorHeaders(tokens, origin: origin, binding: pendingBinding, session: current, actorID: options.accountID),
                beforeRequest: { try $0.content.encode(ActionBody(action: export, locale: "ko", credential: pendingAssertion.credential)) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            let afterLogout = try await OperatorAuditEvent.query(on: app.db).filter(\.$action == "operator.audit.export").count()
            XCTAssertEqual(afterLogout, exports)
            try await app.test(.GET, "api/operator/auth/me", headers: headers,
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            for scenario in ["origin", "uv", "counter"] {
                var deniedOptions: PasskeyController.AuthenticationOptions?, deniedBinding: String?
                try await app.test(.POST, "api/operator/auth/passkey/options", headers: self.operatorHeaders(tokens, origin: origin),
                    beforeRequest: { try $0.content.encode([String: String]()) }, afterResponse: { response async throws in
                        XCTAssertEqual(response.status, .ok)
                        deniedOptions = try response.content.decode(PasskeyController.AuthenticationOptions.self)
                        deniedBinding = self.cookie(response, name: "swr_operator_challenge")
                    })
                let challenge = try XCTUnwrap(deniedOptions).challenge
                let client = try JSONSerialization.data(withJSONObject: ["type": "webauthn.get", "challenge": challenge,
                    "origin": scenario == "origin" ? "https://console.example.com" : origin.origin, "crossOrigin": false])
                let counter: UInt32 = scenario == "counter" ? 20 : 21
                let count = withUnsafeBytes(of: counter.bigEndian) { Data($0) }
                let authenticator = Data(SHA256.hash(data: Data(origin.relyingPartyID.utf8))) + Data([scenario == "uv" ? 0x01 : 0x05]) + count
                let signature = try key.signature(for: authenticator + Data(SHA256.hash(data: client))).derRepresentation
                let encodedID = PasskeyController.base64(id)
                let invalid = PasskeyRealmFixture.Payload(credential: .init(id: encodedID, rawId: encodedID,
                    response: .init(clientDataJSON: PasskeyController.base64(client),
                                    authenticatorData: PasskeyController.base64(authenticator), signature: PasskeyController.base64(signature))))
                for _ in 0..<2 {
                    try await app.test(.POST, "api/operator/auth/passkey",
                        headers: self.operatorHeaders(tokens, origin: origin, binding: XCTUnwrap(deniedBinding)),
                        beforeRequest: { try $0.content.encode(invalid) }, afterResponse: { response async in
                            XCTAssertEqual(response.status, .unauthorized, scenario)
                            XCTAssertNil(self.cookie(response, name: "swr_operator_session"))
                        })
                }
                let savedKey = try await OperatorPasskey.query(on: app.db).filter(\.$account.$id == options.accountID).first()
                XCTAssertEqual(savedKey?.signCount, 20, scenario)
            }
            let remaining = try await OperatorSession.query(on: app.db).filter(\.$revokedAt == nil).count()
            let customers = try await Session.query(on: app.db).count()
            XCTAssertEqual(remaining, 0); XCTAssertEqual(customers, 0)
        }
    }

    private func runSupplyChainExceptionFixture(_ app: Application, package: UUID, tokens: TokenHasher, origin: OperatorOrigin,
        actor: UUID, session: String, key: P256.Signing.PrivateKey, credentialID: Data) async throws {
        let sql = try PublishJobs.sql(app.db), candidateID = UUID()
        let archive = String(repeating: "a", count: 64)
        let raw = Data("verified input fixture".utf8)
        let digest = SourceArchiveChecksum.sha256Hex(Array(raw))
        try await sql.raw("""
            INSERT INTO package_supply_chain_policies (package_id, mode, max_age_seconds, reject_advisories, prohibited_licenses)
            VALUES (\(bind: package), 'enforce', 3600, true, ARRAY[]::text[])
            """).run()
        try await sql.raw("""
            INSERT INTO candidate_release_evidence
                (id, package_id, version, archive_sha256, provenance_sha256, sbom_sha256, provenance, sbom, builder_id)
            VALUES (\(bind: candidateID), \(bind: package), '2.0.0', \(bind: archive), \(bind: digest), \(bind: digest),
                    \(bind: raw), \(bind: raw), 'fixture')
            """).run()
        let report = try await sql.raw("""
            INSERT INTO candidate_supply_chain_reports
                (package_id, version, archive_sha256, provenance_sha256, source, queried_at, data_updated_at,
                 source_available, coverage_complete, identifiers, database_sha256, valid_until)
            VALUES (\(bind: package), '2.0.0', \(bind: archive), \(bind: digest), 'osv', now(), now(), true, true, ARRAY['OSV-1'], repeat('a',64), now() + interval '10 minutes')
            RETURNING revision
            """).first()
        let original = try XCTUnwrap(report).decode(column: "revision", as: UUID.self)
        let lookup = "api/operator/auth/supply-chain/candidates/\(candidateID)"
        let headers = operatorHeaders(tokens, origin: origin, session: session, actorID: actor)
        try await app.test(.GET, lookup, headers: headers) { response async throws in
            XCTAssertEqual(response.status, .ok)
            let content = try response.content.decode(OperatorSupplyChainExceptions.Review.self)
            XCTAssertEqual(content.candidate.candidateID, candidateID)
            XCTAssertEqual(content.findings.first?.reportRevision, original)
            XCTAssertEqual(content.findings.first?.databaseSHA256, String(repeating: "a", count: 64))
            XCTAssertNotNil(content.findings.first?.validUntil)
            XCTAssertTrue(content.activeExceptions.isEmpty)
        }
        let expires = Int(Date().addingTimeInterval(900).timeIntervalSince1970)
        let cause = "Reviewed risk for this candidate"
        let stale = OperatorSensitiveAction.approveSupplyChainException(.init(candidateID: candidateID, reportRevision: original,
            source: .osv, identifier: "OSV-1", expiresAtEpochSeconds: expires), reason: cause)
        let challenge = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: stale)
        let newReport = try await sql.raw("""
            UPDATE candidate_supply_chain_reports SET queried_at = clock_timestamp() WHERE revision = \(bind: original) RETURNING revision
            """).first()
        let current = try XCTUnwrap(newReport).decode(column: "revision", as: UUID.self)
        XCTAssertNotEqual(original, current)
        _ = try await finishSupplyChainAction(app, action: stale, challenge: challenge, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 10, expected: .conflict)
        _ = try await finishSupplyChainAction(app, action: stale, challenge: challenge, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 10, expected: .unauthorized)
        let denied = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == candidateID)
            .filter(\.$action == "operator.action.denied").count()
        XCTAssertEqual(denied, 2)

        let approval = OperatorSensitiveAction.approveSupplyChainException(.init(candidateID: candidateID, reportRevision: current,
            source: .osv, identifier: "OSV-1", expiresAtEpochSeconds: expires), reason: cause)
        let approvalChallenge = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: approval)
        let exception = try await finishSupplyChainAction(app, action: approval, challenge: approvalChallenge, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 11, expected: .ok)
        let exceptionID = try XCTUnwrap(exception)
        let withException = try await PublishSupplyChainGate.evaluate(package: package, version: "2.0.0", archive: archive, on: sql)
        XCTAssertEqual(withException?.decision, .hold)
        XCTAssertEqual(withException?.exceptionCount, 1)

        let revoke = OperatorSensitiveAction.revokeSupplyChainException(exceptionID: exceptionID, reason: "Risk review withdrawn")
        let revocation = try await actionChallenge(app, tokens: tokens, origin: origin, session: session, actorID: actor, action: revoke)
        let revoked = try await finishSupplyChainAction(app, action: revoke, challenge: revocation, tokens: tokens,
            origin: origin, actor: actor, session: session, key: key, credentialID: credentialID, counter: 12, expected: .ok)
        XCTAssertEqual(revoked, exceptionID)
        let afterRevocation = try await PublishSupplyChainGate.evaluate(package: package, version: "2.0.0", archive: archive, on: sql)
        XCTAssertEqual(afterRevocation?.decision, .reject)
        let events = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == exceptionID).all()
        XCTAssertEqual(Set(events.map(\.action)), ["operator.supply-chain-exception.approved", "operator.supply-chain-exception.revoked"])
        XCTAssertEqual(Set(events.compactMap(\.reason)), [cause, "Risk review withdrawn"])
        try await sql.raw("DELETE FROM candidate_release_evidence WHERE id = \(bind: candidateID)").run()
        let history = try await sql.raw("""
            SELECT report_revision FROM supply_chain_exception_history WHERE exception_id = \(bind: exceptionID)
            """).first()
        XCTAssertEqual(try XCTUnwrap(history).decode(column: "report_revision", as: UUID.self), current)
    }

    func testOperatorActionHTTPRejectsInvalidWirePayloadWithoutIssuingChallenge() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-action-wire-fixture"), now = Date()
            let (account, session, _, _) = try await self.seedSession(app, now: now, role: .superadmin)
            let token = tokens.generate(); session.tokenHash = token.hash; try await session.update(on: app.db)
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens; RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            for payload in [
                ["kind": "invite", "email": "not-an-email", "role": "support"],
                ["kind": "invite", "email": "target@external.example", "role": "unsupported"],
                ["kind": "invite", "email": "target@external.example", "role": "support", "extra": "ignored?"],
                ["kind": "cancelInvitation", "invitationID": "malformed"],
            ] {
                try await app.test(.POST, "api/operator/auth/action/options",
                    headers: self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: account.id),
                    beforeRequest: { try $0.content.encode(payload, as: .json) },
                    afterResponse: { response async in XCTAssertEqual(response.status, .badRequest) })
            }
            let challenges = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertEqual(challenges, 0)
        }
    }

    func testDisplayedOperatorCannotActThroughAnotherOperatorsCurrentSession() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-stale-display-fixture"), now = Date()
            let (shown, _, _, _) = try await self.seedSession(app, now: now, email: "shown@external.example", role: .superadmin)
            let (actual, session, _, _) = try await self.seedSession(app, now: now, email: "actual@external.example", role: .superadmin)
            let token = tokens.generate(); session.tokenHash = token.hash; try await session.update(on: app.db)
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens; RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            var headers = self.operatorHeaders(tokens, origin: origin, session: token.plaintext)
            headers.add(name: "X-Operator-Account-ID", value: try shown.requireID().uuidString)
            try await app.test(.POST, "api/operator/auth/action/options", headers: headers,
                beforeRequest: { try $0.content.encode(OperatorSensitiveAction.invite(email: "target@external.example", role: .auditor), as: .json) },
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            try await app.test(.GET, "api/operator/auth/me", headers: headers,
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            try await app.test(.POST, "api/operator/auth/logout", headers: headers,
                afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
            let preserved = try await OperatorSession.find(session.requireID(), on: app.db)
            XCTAssertTrue(preserved?.$account.id == actual.id)
            let challenges = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertEqual(challenges, 0)
            let actualID = try actual.requireID()
            let denials = try await OperatorAuditEvent.query(on: app.db).filter(\.$action == "operator.context.denied").all()
            XCTAssertEqual(denials.count, 3)
            XCTAssertTrue(denials.allSatisfy { $0.actorID == actualID && $0.outcome == "denied" })
            try await app.test(.GET, "api/operator/auth/me",
                headers: self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: actualID),
                afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    XCTAssertEqual(try response.content.decode(OperatorAuthController.LoginResult.self).account.id, actualID)
                })
        }
    }

    func testInvitationCannotStartEnrollmentBeforeDeliveryIsConfirmed() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-undelivered-invitation-fixture"), now = Date()
            let (issuer, _, _, _) = try await self.seedSession(app, now: now, role: .superadmin)
            let (invite, token) = try await self.invitation(app, tokens: tokens, email: "undelivered@external.example", now: now)
            invite.$issuer.id = try issuer.requireID(); try await invite.update(on: app.db)
            let origin = try OperatorOrigin("https://admin.example.com", production: true)
            do {
                _ = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                    .beginEnrollment(token: token, bindingHash: tokens.generate().hash)
                XCTFail("Unconfirmed delivery allowed enrollment")
            } catch {}
            let target = try await OperatorAccount.query(on: app.db).filter(\.$email == invite.email).first()
            let challenges = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertNil(target); XCTAssertEqual(challenges, 0)
            let store = OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
            let inviteID = try invite.requireID(), hash = invite.tokenHash
            let confirm: @Sendable () async -> Bool = {
                do { try await store.confirmDelivery(invitationID: inviteID, tokenHash: hash); return true }
                catch { return false }
            }
            async let first = confirm()
            async let second = confirm()
            let outcomes = await [first, second]
            XCTAssertEqual(outcomes.filter { $0 }.count, 1)
            let auditCount = try await OperatorAuditEvent.query(on: app.db)
                .filter(\.$action == "operator.invitation.delivery-confirmed").count()
            XCTAssertEqual(auditCount, 1)
            let enrollment = try await store.beginEnrollment(token: token, bindingHash: tokens.generate().hash)
            let pending = try await OperatorAccount.find(enrollment.accountID, on: app.db)
            XCTAssertEqual(pending?.state, .pending)
        }
    }

    func testDeliveryConfirmationAuditFailureLeavesInvitationUnusable() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-delivery-audit-fixture"), now = Date()
            let (issuer, _, _, _) = try await self.seedSession(app, now: now, role: .superadmin)
            let (invite, token) = try await self.invitation(app, tokens: tokens, email: "audit-failure@external.example", now: now)
            invite.$issuer.id = try issuer.requireID(); try await invite.update(on: app.db)
            guard let sql = app.db as? any SQLDatabase else { return XCTFail("PostgreSQL SQL required") }
            try await sql.raw("ALTER TABLE operator_audit_events ADD CONSTRAINT fixture_no_delivery_confirmation CHECK (action <> 'operator.invitation.delivery-confirmed')").run()
            let origin = try OperatorOrigin("https://admin.example.com", production: true)
            let store = OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
            do {
                try await store.confirmDelivery(invitationID: invite.requireID(), tokenHash: invite.tokenHash)
                XCTFail("Confirmation committed without required audit")
            } catch {}
            let saved = try await OperatorInvitation.find(invite.requireID(), on: app.db)
            XCTAssertNil(saved?.deliveryConfirmedAt)
            do {
                _ = try await store.beginEnrollment(token: token, bindingHash: tokens.generate().hash)
                XCTFail("Failed confirmation left a usable invitation")
            } catch {}
            let target = try await OperatorAccount.query(on: app.db).filter(\.$email == invite.email).first()
            XCTAssertNil(target)
        }
    }

    func testDeliveryConfirmationCannotReviveCancelledExpiredOrRevokedInvitations() async throws {
        for scenario in ["cancelled", "expired", "revoked"] {
            try await withDB { app in
                let tokens = try TokenHasher(pepper: "operator-delivery-denial-fixture"), now = Date()
                let (issuer, _, grant, _) = try await self.seedSession(app, now: now, role: .superadmin)
                let (invite, _) = try await self.invitation(app, tokens: tokens, email: "delivery-denial@external.example", now: now)
                invite.$issuer.id = try issuer.requireID()
                if scenario == "cancelled" { invite.cancelledAt = now }
                if scenario == "expired" { invite.createdAt = now.addingTimeInterval(-2); invite.expiresAt = now.addingTimeInterval(-1) }
                try await invite.update(on: app.db)
                if scenario == "revoked" { grant.revokedAt = now; try await grant.update(on: app.db) }
                let origin = try OperatorOrigin("https://admin.example.com", production: true)
                do {
                    try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                        .confirmDelivery(invitationID: invite.requireID(), tokenHash: invite.tokenHash)
                    XCTFail("Invalid invitation confirmed: \(scenario)")
                } catch {}
                let saved = try await OperatorInvitation.find(invite.requireID(), on: app.db)
                XCTAssertNil(saved?.deliveryConfirmedAt)
            }
        }
    }

    func testSupportOperatorCannotListTargetsOrRequestPrivilegedActionChallenges() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-action-denial-fixture"), now = Date()
            let (account, session, _, _) = try await self.seedSession(app, now: now)
            let token = tokens.generate()
            session.tokenHash = token.hash; try await session.update(on: app.db)
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens; RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            try await app.test(.GET, "api/operator/auth/me",
                headers: self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: account.id),
                afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    let identity = try response.content.decode(OperatorAuthController.LoginResult.self)
                    XCTAssertTrue(identity.allowedActions.isEmpty)
                    XCTAssertNil(identity.roleTargets)
                })
            try await app.test(.POST, "api/operator/auth/release",
                headers: self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: account.id),
                beforeRequest: { try $0.content.encode(["scope": "fixture", "name": "quarantine", "version": "1.0.0"]) },
                afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            for action in [
                OperatorSensitiveAction.invite(email: "target@external.example", role: .support),
                .cancelInvitation(UUID()),
                .changeRole(operatorID: UUID(), role: .superadmin, grant: true, reason: "Fixture"),
                .changeRole(operatorID: UUID(), role: .support, grant: false, reason: "Fixture"),
            ] {
                try await app.test(.POST, "api/operator/auth/action/options",
                    headers: self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: account.id),
                    beforeRequest: { try $0.content.encode(action, as: .json) },
                    afterResponse: { response async in XCTAssertEqual(response.status, .forbidden) })
            }
            let challenges = try await OperatorChallenge.query(on: app.db).count()
            let invitations = try await OperatorInvitation.query(on: app.db).count()
            XCTAssertEqual(challenges, 0); XCTAssertEqual(invitations, 0)
        }
    }

    func testSensitiveActionsRejectMissingBindingAndInvalidRequestBoundaries() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-boundary-fixture")
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens
            RegistryRouting.installProblemRenderer(app)
            configureTrustedPublishing(app, enabled: true, noOutbound: false)
            try app.register(collection: OperatorAuthController(origin: origin))
            let (account, session, _, _) = try await self.seedSession(app, now: Date(), role: .superadmin)
            let token = tokens.generate()
            session.tokenHash = token.hash
            try await session.update(on: app.db)
            let headers = self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: account.id)
            var noCSRF = headers, wrongHost = headers, wrongOrigin = headers
            noCSRF.remove(name: "X-CSRF-Token")
            wrongHost.replaceOrAdd(name: "Host", value: "app.example.com")
            wrongOrigin.replaceOrAdd(name: "Origin", value: "https://app.example.com")
            let assertion = try PasskeyRealmFixture.assertion(key: P256.Signing.PrivateKey(), credentialID: Data("boundary".utf8),
                challenge: PasskeyController.base64(Data(repeating: 1, count: 32)), origin: XCTUnwrap(URL(string: origin.origin)), counter: 1)
            for action in OperatorActionContextTests.actions {
                let body = ActionBody(action: action, locale: "ko", credential: assertion.credential)
                for invalid in [noCSRF, wrongHost, wrongOrigin] {
                    try await app.test(.POST, "api/operator/auth/action/options", headers: invalid,
                        beforeRequest: { try $0.content.encode(action, as: .json) },
                        afterResponse: { response async in XCTAssertEqual(response.status, .forbidden, action.key.rawValue) })
                    try await app.test(.POST, "api/operator/auth/action", headers: invalid,
                        beforeRequest: { try $0.content.encode(body) },
                        afterResponse: { response async in XCTAssertEqual(response.status, .forbidden, action.key.rawValue) })
                }
                try await app.test(.POST, "api/operator/auth/action", headers: headers,
                    beforeRequest: { try $0.content.encode(body) },
                    afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized, action.key.rawValue) })
            }
            let issued = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertEqual(issued, 0)
        }
    }

    func testSensitiveActionOptionsRequireAnAllowedActiveOperatorRole() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-role-matrix-fixture")
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens
            configureTrustedPublishing(app, enabled: true, noOutbound: false)
            try app.register(collection: OperatorAuthController(origin: origin))

            let actions = OperatorActionContextTests.actions
            XCTAssertEqual(Set(actions.map(\.key)), Set(OperatorActionKey.allCases))
            let releaseActions: Set<OperatorActionKey> = [.quarantineRelease, .restoreRelease]
            let scenarios: [(roles: [OperatorRole], allowed: Set<OperatorActionKey>)] = [
                ([.superadmin], Set(actions.map(\.key))),
                ([.security], releaseActions),
                ([.auditor], []),
                ([.support], []),
                ([.billing], []),
                ([.operator], []),
                ([.operator, .auditor, .support, .billing], []),
                ([.security, .auditor, .billing], releaseActions),
            ]

            for (index, scenario) in scenarios.enumerated() {
                let now = Date()
                let (account, session, _, _) = try await self.seedSession(
                    app, now: now, email: "operator-\(index)@external.example", role: scenario.roles[0],
                    additionalRoles: Array(scenario.roles.dropFirst())
                )
                let accountID = try account.requireID()
                let token = tokens.generate()
                session.tokenHash = token.hash
                try await session.update(on: app.db)
                let headers = self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: accountID)
                for action in actions {
                    let allowed = scenario.allowed.contains(action.key)
                    try await app.test(.POST, "api/operator/auth/action/options", headers: headers,
                        beforeRequest: { try $0.content.encode(action, as: .json) }, afterResponse: { response async throws in
                            XCTAssertEqual(response.status, allowed ? .ok : .forbidden, "\(scenario.roles): \(action.key)")
                            if allowed {
                                let options = try response.content.decode(PasskeyController.AuthenticationOptions.self)
                                XCTAssertEqual(options.userVerification, "required")
                            }
                        })
                }
                let issued = try await OperatorChallenge.query(on: app.db).filter(\.$account.$id == accountID).count()
                XCTAssertEqual(issued, scenario.allowed.count)
            }
        }
    }

    func testOperatorAuditRequiresAllowedRoleAndCommittedReadAudit() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-audit-fixture")
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            let targetID = UUID()
            let event = OperatorAuditEvent()
            event.subjectID = targetID
            event.action = "operator.fixture.audit"; event.outcome = "success"; event.createdAt = Date()
            event.reason = "fixture-private-reason"
            try await event.create(on: app.db)

            var auditorHeaders = HTTPHeaders()
            for role: OperatorRole in [.support, .auditor, .superadmin] {
                let (account, session, _, _) = try await self.seedSession(
                    app, now: Date(), email: "\(role.rawValue)@external.example", role: role
                )
                let token = tokens.generate()
                session.tokenHash = token.hash
                try await session.update(on: app.db)
                let headers = self.operatorHeaders(tokens, origin: origin, session: token.plaintext, actorID: account.id)
                if role == .auditor { auditorHeaders = headers }
                try await app.test(.GET, "api/operator/auth/audit", headers: headers, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, role == .support ? .forbidden : .ok)
                    if role != .support {
                        XCTAssertTrue(response.headers[.cacheControl].flatMap { $0.split(separator: ",") }.contains {
                            $0.trimmingCharacters(in: .whitespaces) == "no-store"
                        })
                        XCTAssertFalse(response.body.string.contains("fixture-private-reason"))
                        let items = try response.content.decode([OperatorAuthController.OperatorAuditItem].self)
                        XCTAssertTrue(items.contains { $0.action == "operator.fixture.audit" })
                    }
                })
            }
            let matchingID = try event.requireID()
            try await app.test(.GET, "api/operator/auth/audit?action=operator.fixture.audit&subjectID=\(targetID)",
                headers: auditorHeaders, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    let items = try response.content.decode([OperatorAuthController.OperatorAuditItem].self)
                    XCTAssertEqual(items.map(\.id), [matchingID])
                    XCTAssertFalse(response.body.string.contains("fixture-private-reason"))
                })
            try await app.test(.GET, "api/operator/auth/audit?action=operator.audit.read&subjectID=\(targetID)",
                headers: auditorHeaders, afterResponse: { response async throws in
                    XCTAssertEqual(response.status, .ok)
                    XCTAssertTrue(try response.content.decode([OperatorAuthController.OperatorAuditItem].self).isEmpty)
                })
            try await app.test(.GET, "api/operator/auth/audit?subjectID=invalid",
                headers: auditorHeaders, afterResponse: { response async in
                    XCTAssertEqual(response.status, .badRequest)
                })
            let reads = try await OperatorAuditEvent.query(on: app.db).filter(\.$action == "operator.audit.read").count()
            XCTAssertEqual(reads, 4)
            guard let sql = app.db as? any SQLDatabase else { return XCTFail("PostgreSQL SQL required") }
            try await sql.raw("ALTER TABLE operator_audit_events ADD CONSTRAINT fixture_no_audit_read CHECK (action <> 'operator.audit.read') NOT VALID").run()
            try await app.test(.GET, "api/operator/auth/audit", headers: auditorHeaders, afterResponse: { response async in
                XCTAssertEqual(response.status, .internalServerError)
                XCTAssertFalse(response.body.string.contains("operator.fixture.audit"))
            })
        }
    }

    func testInvitationCompletionRechecksIssuerAndEnrollmentDeadline() async throws {
        try await withDB { app in
            let start = Date().addingTimeInterval(-360)
            let tokens = try TokenHasher(pepper: "operator-acceptance-fixture")
            let origin = try OperatorOrigin("https://admin.example.com", production: false)
            app.tokenHasher = tokens
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OperatorAuthController(origin: origin))
            let (issuer, _, grant, _) = try await self.seedSession(app, now: start, role: .superadmin)
            let store = OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
            for revoked in [false, true] {
                let email = revoked ? "revoked@external.example" : "expired@external.example"
                let (invite, token) = try await self.invitation(app, tokens: tokens, email: email, now: start)
                invite.$issuer.id = try issuer.requireID()
                invite.deliveryConfirmedAt = start
                try await invite.update(on: app.db)
                let browser = tokens.generate().plaintext
                let options = try await store.beginEnrollment(token: token,
                    bindingHash: OperatorAuthController.bindingHash(browser, tokens: tokens), now: revoked ? Date() : start)
                let registration = try PasskeyRealmFixture.registration(key: P256.Signing.PrivateKey(), credentialID: Data(UUID().uuidString.utf8),
                    challenge: options.challenge, origin: XCTUnwrap(URL(string: origin.origin)))
                XCTAssertGreaterThan(invite.expiresAt, Date())
                XCTAssertEqual(options.expiresAt > Date(), revoked)
                if revoked {
                    grant.revokedAt = Date()
                    try await grant.update(on: app.db)
                }
                try await app.test(.POST, "api/operator/auth/invitation/complete",
                    headers: self.operatorHeaders(tokens, origin: origin, binding: browser),
                    beforeRequest: { try $0.content.encode(EnrollmentBody(accountID: options.accountID, name: "Target", credential: registration.credential)) },
                    afterResponse: { response async in XCTAssertEqual(response.status, .unauthorized) })
                let stored = try await OperatorInvitation.find(invite.requireID(), on: app.db)
                XCTAssertNil(try XCTUnwrap(stored).acceptedAt)
                let keys = try await OperatorPasskey.query(on: app.db).filter(\.$account.$id == options.accountID).count()
                let grants = try await OperatorGrant.query(on: app.db).filter(\.$account.$id == options.accountID).count()
                XCTAssertEqual(keys, 0)
                XCTAssertEqual(grants, 0)
            }
        }
    }

    func testInvitationFromRevokedIssuerCannotStartEnrollment() async throws {
        try await withDB { app in
            let now = Date(), tokens = try TokenHasher(pepper: "operator-revoked-issuer-fixture")
            let (issuer, _, grant, _) = try await self.seedSession(app, now: now, role: .superadmin)
            let (invite, token) = try await self.invitation(app, tokens: tokens, email: "target@external.example", now: now)
            invite.$issuer.id = try issuer.requireID(); invite.deliveryConfirmedAt = now; try await invite.update(on: app.db)
            grant.revokedAt = now; try await grant.update(on: app.db)
            let origin = try OperatorOrigin("https://admin.example.com", production: true)
            do {
                _ = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                    .beginEnrollment(token: token, bindingHash: tokens.generate().hash, now: now)
                XCTFail("Revoked issuer authorized enrollment")
            } catch {}
            let target = try await OperatorAccount.query(on: app.db).filter(\.$email == invite.email).first()
            XCTAssertNil(target)
        }
    }

    private func invitation(_ app: Application, tokens: TokenHasher, email: String, now: Date) async throws -> (OperatorInvitation, String) {
        let token = tokens.generate(), row = OperatorInvitation()
        row.email = email; row.role = .support; row.tokenHash = token.hash
        row.createdAt = now; row.expiresAt = now.addingTimeInterval(1800)
        try await row.create(on: app.db)
        return (row, token.plaintext)
    }

    func testInvitationEmailProofCreatesOnlyPendingIdentityAndBoundChallenge() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-invite-fixture"), now = Date()
            let origin = try OperatorOrigin("https://admin.example.com", production: true)
            let (invite, token) = try await self.invitation(app, tokens: tokens, email: "external@another.example", now: now)
            let binding = tokens.generate().hash
            let value = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                .beginEnrollment(token: token, bindingHash: binding, now: now)
            let account = try await OperatorAccount.find(value.accountID, on: app.db)
            XCTAssertEqual(account?.state, .pending); XCTAssertNotNil(account?.emailVerifiedAt)
            let grants = try await OperatorGrant.query(on: app.db).count()
            let sessions = try await OperatorSession.query(on: app.db).count()
            XCTAssertEqual(grants, 0); XCTAssertEqual(sessions, 0)
            let saved = try await OperatorInvitation.find(invite.requireID(), on: app.db)
            XCTAssertNil(saved?.acceptedAt)
            let payload = try await OperatorChallengeStore(database: app.db, tokens: tokens)
                .consume(challenge: value.challenge, operatorID: value.accountID, purpose: .enrollment,
                         bindingHash: binding, now: now)
            let context = try JSONDecoder().decode(OperatorEnrollmentContext.self, from: payload)
            XCTAssertEqual(context.operatorID, value.accountID)
            XCTAssertEqual(context.invitationID, invite.id); XCTAssertEqual(context.role.rawValue, "support")
            XCTAssertEqual(context.origin, origin.origin)
        }
    }

    func testExpiredCancelledAndExistingOperatorInvitesCannotCreateEnrollment() async throws {
        for scenario in ["expired", "cancelled", "active"] {
            try await withDB { app in
                let tokens = try TokenHasher(pepper: "operator-invite-denial-fixture"), now = Date()
                let email = "invite-denial@external.example"
                let (invite, token) = try await self.invitation(app, tokens: tokens, email: email, now: now)
                if scenario == "cancelled" { invite.cancelledAt = now; try await invite.update(on: app.db) }
                if scenario == "active" {
                    let existing = try OperatorAccount(email: email, name: "Existing")
                    existing.emailVerifiedAt = now; existing.state = .active
                    try await existing.create(on: app.db)
                }
                let origin = try OperatorOrigin("https://admin.example.com", production: true)
                do {
                    _ = try await OperatorInvitationStore(database: app.db, tokens: tokens, origin: origin)
                        .beginEnrollment(token: token, bindingHash: tokens.generate().hash,
                                         now: scenario == "expired" ? now.addingTimeInterval(1800) : now)
                    XCTFail("Invalid enrollment accepted: \(scenario)")
                } catch {}
                let challenges = try await OperatorChallenge.query(on: app.db).count()
                let grants = try await OperatorGrant.query(on: app.db).count()
                XCTAssertEqual(challenges, 0); XCTAssertEqual(grants, 0)
            }
        }
    }

    func testChallengeBindingAndPurposeCannotMoveAndConcurrentConsumptionCommitsOnce() async throws {
        try await withDB { app in
            let tokens = try TokenHasher(pepper: "operator-challenge-store-fixture"), now = Date()
            let store = OperatorChallengeStore(database: app.db, tokens: tokens), binding = tokens.generate().hash
            let payload = Data("synthetic-login-context".utf8)
            let challenge = try await store.issue(operatorID: nil, purpose: .login, bindingHash: binding,
                context: payload, now: now, expiresAt: now.addingTimeInterval(300))
            for scenario in ["binding", "purpose", "actor"] {
                do {
                    _ = try await store.consume(challenge: challenge, operatorID: scenario == "actor" ? UUID() : nil,
                        purpose: scenario == "purpose" ? .enrollment : .login,
                        bindingHash: scenario == "binding" ? tokens.generate().hash : binding, now: now)
                    XCTFail("Foreign challenge context accepted")
                } catch {}
            }
            let retained = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertEqual(retained, 1)
            let consume: @Sendable () async -> Bool = {
                do {
                    let value = try await store.consume(challenge: challenge, operatorID: nil, purpose: .login, bindingHash: binding, now: now)
                    return value == payload
                } catch { return false }
            }
            async let first = consume()
            async let second = consume()
            let outcomes = await [first, second]
            XCTAssertEqual(outcomes.filter { $0 }.count, 1)
            let remaining = try await OperatorChallenge.query(on: app.db).count()
            XCTAssertEqual(remaining, 0)
        }
    }

    func testExpiredAndTamperedChallengesAreConsumedWithoutReturningContext() async throws {
        for tampered in [false, true] {
            try await withDB { app in
                let tokens = try TokenHasher(pepper: "operator-challenge-invalid-fixture"), now = Date()
                let store = OperatorChallengeStore(database: app.db, tokens: tokens), binding = tokens.generate().hash
                let challenge = try await store.issue(operatorID: nil, purpose: .login, bindingHash: binding,
                    context: Data([1]), now: now, expiresAt: now.addingTimeInterval(300))
                if tampered {
                    let found = try await OperatorChallenge.query(on: app.db).first()
                    let row = try XCTUnwrap(found)
                    row.context = Data([1]); try await row.update(on: app.db)
                }
                do {
                    _ = try await store.consume(challenge: challenge, operatorID: nil, purpose: .login,
                        bindingHash: binding, now: tampered ? now : now.addingTimeInterval(300))
                    XCTFail("Expired or tampered context accepted")
                } catch {}
                let remaining = try await OperatorChallenge.query(on: app.db).count()
                XCTAssertEqual(remaining, 0)
            }
        }
    }

    func testOperatorAuditIsAppendOnlyAndRollsBackWithItsTransaction() async throws {
        try await withDB { app in
            let event = OperatorAuditEvent()
            event.actorID = UUID(); event.subjectID = UUID()
            event.action = "operator.invitation.created"; event.outcome = "success"; event.createdAt = Date()
            try await event.create(on: app.db)
            guard let sql = app.db as? any SQLDatabase else { return XCTFail("PostgreSQL SQL required") }
            let statements: [SQLQueryString] = ["UPDATE operator_audit_events SET outcome = 'denied'",
                                               "DELETE FROM operator_audit_events", "TRUNCATE operator_audit_events"]
            for statement in statements {
                do { try await sql.raw(statement).run(); XCTFail("Audit mutation accepted") } catch {}
            }
            let retained = try await OperatorAuditEvent.find(event.requireID(), on: app.db)
            XCTAssertEqual(retained?.outcome, "success")
            enum Injected: Error { case failure }
            do {
                try await app.db.transaction { tx in
                    let rollback = OperatorAuditEvent()
                    rollback.action = "operator.login.succeeded"; rollback.outcome = "success"; rollback.createdAt = Date()
                    try await rollback.create(on: tx)
                    throw Injected.failure
                }
                XCTFail("Injected rollback did not throw")
            } catch { XCTAssertTrue(error is Injected) }
            let count = try await OperatorAuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }

    func testOperatorSessionResolvesOnlyCurrentEligibleOperatorAndExtendsIdleDeadline() async throws {
        try await withDB { app in
            let now = Date(), (account, session, _, _) = try await self.seedSession(app, now: now)
            let store = OperatorSessionStore(database: app.db, relyingPartyID: "admin.example.com")
            let actor = try await store.resolve(tokenHash: session.tokenHash, now: now)
            XCTAssertEqual(actor?.id, account.id); XCTAssertEqual(actor?.roles.map(\.rawValue), ["support"])
            let saved = try await OperatorSession.find(session.requireID(), on: app.db)
            XCTAssertEqual(try XCTUnwrap(saved).idleExpiresAt.timeIntervalSince(now), 900, accuracy: 0.001)
            let customer = User(email: "customer@example.com", name: "Customer")
            try await customer.create(on: app.db)
            let customerHash = String(repeating: "b", count: 64)
            try await Session(userID: customer.requireID(), tokenHash: customerHash, expiresAt: now.addingTimeInterval(3600)).create(on: app.db)
            let rejected = try await store.resolve(tokenHash: customerHash, now: now)
            XCTAssertNil(rejected)
        }
    }

    func testOperatorSessionRejectsRevokedAuthorityAndExpiredCredentials() async throws {
        for scenario in ["suspended", "grant", "passkey", "rp", "absolute", "idle", "revoked"] {
            try await withDB { app in
                let now = Date(), (account, session, grant, key) = try await self.seedSession(app, now: now)
                switch scenario {
                case "suspended": account.state = .suspended; try await account.update(on: app.db)
                case "grant": grant.revokedAt = now; try await grant.update(on: app.db)
                case "passkey": try await key.delete(on: app.db)
                case "rp": key.relyingPartyID = "console.example.com"; try await key.update(on: app.db)
                case "absolute":
                    session.expiresAt = now.addingTimeInterval(-1); session.idleExpiresAt = now.addingTimeInterval(-2)
                    try await session.update(on: app.db)
                case "idle": session.idleExpiresAt = now.addingTimeInterval(-1); try await session.update(on: app.db)
                default: session.revokedAt = now; try await session.update(on: app.db)
                }
                let actor = try await OperatorSessionStore(database: app.db, relyingPartyID: "admin.example.com")
                    .resolve(tokenHash: session.tokenHash, now: now)
                XCTAssertNil(actor, scenario)
            }
        }
    }

    func testRiskChangesCannotReviveOldSessionsWhenAuthorityIsRestored() async throws {
        for scenario in ["suspended", "email", "role", "grant", "rp", "public-key"] {
            try await withDB { app in
                let now = Date(), (account, first, grant, key) = try await self.seedSession(app, now: now)
                let (_, unrelated, _, _) = try await self.seedSession(app, now: now, email: "unrelated@example.test")
                let accountID = try account.requireID()
                let second = OperatorSession()
                second.$account.id = accountID; second.tokenHash = SourceArchiveChecksum.sha256Hex(Array(UUID().uuidString.utf8))
                second.authenticatedAt = first.authenticatedAt; second.expiresAt = first.expiresAt; second.idleExpiresAt = first.idleExpiresAt
                try await second.create(on: app.db)
                let tokens = try TokenHasher(pepper: "operator-risk-change-fixture")
                _ = try await OperatorChallengeStore(database: app.db, tokens: tokens).issue(operatorID: accountID,
                    purpose: .reauthentication, bindingHash: tokens.hash("browser"), context: Data([1]), now: now,
                    expiresAt: now.addingTimeInterval(300))
                switch scenario {
                case "suspended":
                    account.state = .suspended; try await account.update(on: app.db)
                    account.state = .active; try await account.update(on: app.db)
                case "email":
                    account.email = "changed@example.test"; try await account.update(on: app.db)
                    account.email = "operator@external.example"; try await account.update(on: app.db)
                case "role":
                    grant.role = .auditor; try await grant.update(on: app.db)
                    grant.role = .support; try await grant.update(on: app.db)
                case "grant":
                    grant.revokedAt = now; try await grant.update(on: app.db)
                    grant.revokedAt = nil; try await grant.update(on: app.db)
                case "rp":
                    key.relyingPartyID = "other.example.test"; try await key.update(on: app.db)
                    key.relyingPartyID = "admin.example.com"; try await key.update(on: app.db)
                default:
                    key.publicKey = Data([2]); try await key.update(on: app.db)
                    key.publicKey = Data([1]); try await key.update(on: app.db)
                }
                let store = OperatorSessionStore(database: app.db, relyingPartyID: "admin.example.com")
                for session in [first, second] {
                    let actor = try await store.resolve(tokenHash: session.tokenHash, now: now)
                    XCTAssertNil(actor, "Old session revived after " + scenario)
                    let stored = try await OperatorSession.find(session.requireID(), on: app.db)
                    XCTAssertNotNil(stored?.revokedAt, "All sessions must be permanently revoked after " + scenario)
                }
                let other = try await store.resolve(tokenHash: unrelated.tokenHash, now: now)
                XCTAssertNotNil(other, "Another operator must remain unaffected")
                let challenges = try await OperatorChallenge.query(on: app.db).filter(\.$account.$id == accountID).count()
                XCTAssertEqual(challenges, 0, "Risk changes must invalidate pending actions")
            }
        }
    }

    func testPasskeyCounterAndDisplayNameUpdatesDoNotRevokeSessions() async throws {
        try await withDB { app in
            let now = Date(), (account, session, _, key) = try await self.seedSession(app, now: now)
            key.signCount = 1; key.lastUsedAt = now; key.name = "Renamed key"; try await key.update(on: app.db)
            account.name = "Renamed operator"; try await account.update(on: app.db)
            let actor = try await OperatorSessionStore(database: app.db, relyingPartyID: "admin.example.com")
                .resolve(tokenHash: session.tokenHash, now: now)
            XCTAssertEqual(actor?.name, "Renamed operator")
        }
    }

    func testAddingOrDeletingPasskeyRevokesExistingSessions() async throws {
        for deleting in [false, true] {
            try await withDB { app in
                let now = Date(), (account, session, _, key) = try await self.seedSession(app, now: now)
                if deleting {
                    try await key.delete(on: app.db)
                } else {
                    let added = OperatorPasskey()
                    added.$account.id = try account.requireID(); added.credentialID = "additional-fixture-key"
                    added.relyingPartyID = key.relyingPartyID; added.publicKey = Data([2]); added.signCount = 0
                    added.name = "Additional key"; added.createdAt = now; try await added.create(on: app.db)
                }
                let actor = try await OperatorSessionStore(database: app.db, relyingPartyID: "admin.example.com")
                    .resolve(tokenHash: session.tokenHash, now: now)
                XCTAssertNil(actor)
                let stored = try await OperatorSession.find(session.requireID(), on: app.db)
                XCTAssertNotNil(stored?.revokedAt)
                let accountID = try account.requireID()
                let events = try await OperatorAuditEvent.query(on: app.db).filter(\.$subjectID == accountID)
                    .filter(\.$action == "operator.sessions.revoked").count()
                XCTAssertEqual(events, 1)
            }
        }
    }

    func testRiskChangeRollsBackWhenRequiredRevocationAuditFails() async throws {
        try await withDB { app in
            let now = Date(), (account, session, _, _) = try await self.seedSession(app, now: now)
            guard let sql = app.db as? any SQLDatabase else { return XCTFail("PostgreSQL SQL required") }
            try await sql.raw("ALTER TABLE operator_audit_events ADD CONSTRAINT fixture_no_revocation_audit CHECK (action <> 'operator.sessions.revoked')").run()
            do {
                account.state = .suspended; try await account.update(on: app.db)
                XCTFail("Authority changed without required revocation audit")
            } catch {}
            let savedAccount = try await OperatorAccount.find(account.requireID(), on: app.db)
            let savedSession = try await OperatorSession.find(session.requireID(), on: app.db)
            XCTAssertEqual(savedAccount?.state, .active); XCTAssertNil(savedSession?.revokedAt)
            let actor = try await OperatorSessionStore(database: app.db, relyingPartyID: "admin.example.com")
                .resolve(tokenHash: session.tokenHash, now: now)
            XCTAssertNotNil(actor)
        }
    }

    func testCustomerAndOperatorWithSameUUIDAndEmailRemainIndependent() async throws {
        try await withDB { app in
            let id = UUID()
            let customer = User(id: id, email: "same@external.example", name: "Customer")
            try await customer.create(on: app.db)
            let account = try OperatorAccount(id: id, email: customer.email, name: "Operator")
            try await account.create(on: app.db)
            let grants = try await OperatorGrant.query(on: app.db).count()
            XCTAssertEqual(grants, 0)
            XCTAssertEqual(account.state, .pending)
            try await customer.delete(on: app.db)
            let retained = try await OperatorAccount.find(id, on: app.db)
            XCTAssertEqual(retained?.email, "same@external.example")
        }
    }

    func testUnverifiedActivationAndInvalidRoleAreRejectedByDatabase() async throws {
        try await withDB { app in
            let account = try OperatorAccount(email: "owner@external.example", name: "Owner")
            try await account.create(on: app.db)
            account.state = .active
            do {
                try await account.update(on: app.db)
                XCTFail("Unverified operator activated")
            } catch {}
            let saved = try await OperatorAccount.find(account.requireID(), on: app.db)
            XCTAssertEqual(saved?.state, .pending)
            guard let sql = app.db as? any SQLDatabase else { return XCTFail("PostgreSQL SQL required") }
            do {
                try await sql.raw("""
                    INSERT INTO operator_grants (id, operator_id, role, created_at)
                    VALUES (\(bind: UUID()), \(bind: account.requireID()), 'customer-owner', now())
                    """).run()
                XCTFail("Customer role accepted as operator grant")
            } catch {}
            let count = try await OperatorGrant.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testOperatorMigrationRevertPreservesCustomers() async throws {
        try await withDB { app in
            let customer = User(email: "preserved@example.com", name: "Customer")
            try await customer.create(on: app.db)
            try await CreateOperatorBootstrap().revert(on: app.db)
            try await CreateOperatorAccounts().revert(on: app.db)
            let retained = try await User.find(customer.requireID(), on: app.db)
            XCTAssertEqual(retained?.email, customer.email)
            try await CreateOperatorAccounts().prepare(on: app.db)
            try await CreateOperatorBootstrap().prepare(on: app.db)
            try await AddOperatorAuditReason().prepare(on: app.db)
            let count = try await OperatorAccount.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }
}
