import XCTVapor
import Fluent
import FluentPostgresDriver
import RegistryCore
import Crypto
import _CryptoExtras
@testable import RegistryAPI

final class AccountSocialLinkDBTests: XCTestCase {
    private let host = "console.fixture.invalid", origin = "https://console.fixture.invalid"
    private actor Calls {
        var value = 0
        func record() { value += 1 }
        func count() -> Int { value }
    }
    private struct Proved: Sendable {
        let intent: AccountCredentialController.Intent
        let proof: String
        let browser: String
    }
    private struct Started: Sendable {
        let proved: Proved
        let state: String
        let context: AccountSocialProofContext
    }
    private enum Injected: Error { case audit }
    private struct RejectLinkedAudit: AsyncModelMiddleware {
        typealias Model = AuditEvent
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            if model.action == "account.identity.linked" { throw Injected.audit }
            try await next.create(model, on: db)
        }
    }

    private func withDB(rejectAudit: Bool = false, _ body: (Application, TokenHasher, User, String) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable social link PostgreSQL tests are not enabled.") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "account-social-link-fixture"), session = tokens.generate()
            app.tokenHasher = tokens; app.passwordHasher = BcryptPasswordHasher(cost: 4)
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: origin)!)
            configureSessionStore(app); RegistryRouting.installProblemRenderer(app)
            for provider in SocialLoginProvider.allCases {
                app.socialLoginClients[provider] = try SocialLoginClient(provider: provider, clientID: "fixture-" + provider.rawValue,
                    secret: "fixture-secret", tokens: tokens)
            }
            try app.register(collection: AuthController())
            let user = User(email: "link-owner@example.test", name: "Fixture",
                passwordHash: try await BcryptPasswordHasher(cost: 4).hash("current-link-password"))
            try await user.create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            if rejectAudit { app.databases.middleware.use(RejectLinkedAudit(), on: .psql) }
            try await body(app, tokens, user, session.plaintext)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }

    private func cookie(_ name: String, _ headers: HTTPHeaders) -> String? {
        let prefix = name + "="
        return headers[.setCookie].first { $0.hasPrefix(prefix) }?.split(separator: ";", maxSplits: 1).first.map { String($0.dropFirst(prefix.count)) }
    }
    private static func cookies(session: String, proved: Proved, browser: String? = nil, proof: String? = nil) -> HTTPCookies {
        [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof ?? proved.proof),
         "swr_account_binding": .init(string: browser ?? proved.browser)]
    }

    private func prove(_ app: Application, tokens: TokenHasher, userID: UUID, session: String, provider: SocialLoginProvider = .github) async throws -> Proved {
        let intent = AccountCredentialController.Intent(id: UUID(), kind: .link, target: provider.rawValue, locale: "ja")
        var proof: String?, browser: String?
        try await app.test(.POST, "api/account/reauth/password", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.cookie = [SessionCookie.name: .init(string: session)]
            req.addCSRF(hasher: tokens)
            req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: userID.uuidString)
            try req.content.encode(AccountCredentialController.PasswordProof(intent: intent, currentPassword: "current-link-password", code: nil, recoveryCode: nil))
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(try res.content.decode(AccountCredentialController.Ready.self).intentID, intent.id)
            proof = self.cookie("swr_account_proof", res.headers); browser = self.cookie("swr_account_binding", res.headers)
        })
        return Proved(intent: intent, proof: try XCTUnwrap(proof), browser: try XCTUnwrap(browser))
    }

    private func start(_ app: Application, tokens: TokenHasher, user: User, session: String, proved: Proved) async throws -> Started {
        var authorization: String?
        try await app.test(.POST, "api/account/connections/\(proved.intent.target!)/start", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.cookie = Self.cookies(session: session, proved: proved)
            req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
            req.addCSRF(hasher: tokens); try req.content.encode(proved.intent)
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok); XCTAssertTrue(res.headers[.setCookie].isEmpty)
            authorization = try res.content.decode(SocialLoginController.Authorization.self).authorizationURL
        })
        let url = try XCTUnwrap(authorization)
        XCTAssertFalse(url.contains(proved.proof)); XCTAssertFalse(url.contains(proved.browser))
        let items = try XCTUnwrap(URLComponents(string: url)?.queryItems)
        let state = try XCTUnwrap(items.first { $0.name == "state" }?.value)
        let saved = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(state)).first()
        let row = try XCTUnwrap(saved)
        let data = try tokens.openAccountChallenge(XCTUnwrap(row.context), challengeID: row.requireID(), userID: user.requireID(), purpose: .socialLink)
        let context = try JSONDecoder().decode(AccountSocialProofContext.self, from: data)
        guard case let .authorization(verifier, _) = context.payload else { throw OIDCFailure.invalidIdentity }
        XCTAssertEqual(items.first { $0.name == "code_challenge" }?.value, OIDCIdentity.challenge(verifier))
        XCTAssertEqual(context.proofHash, tokens.hash(proved.proof))
        return Started(proved: proved, state: state, context: context)
    }

    private func github(_ app: Application, starts: [Started], afterExchange: @escaping @Sendable () async throws -> Void = {}) -> Calls {
        let calls = Calls(), origin = origin
        app.socialLoginTransport = .init { url, form, authorization in
            await calls.record()
            if url == "https://github.com/login/oauth/access_token" {
                let verifiers = starts.compactMap { started -> String? in
                    guard case let .authorization(verifier, _) = started.context.payload else { return nil }
                    return verifier
                }
                guard let verifier = form?["code_verifier"], verifiers.contains(verifier),
                      form?["client_id"] == "fixture-github", form?["client_secret"] == "fixture-secret",
                      form?["redirect_uri"] == origin + "/api/auth/social/github/callback" else { throw OIDCFailure.invalidIdentity }
                try await afterExchange()
                return Data(#"{"access_token":"fixture-link-access","token_type":"bearer"}"#.utf8)
            }
            guard authorization == "Bearer fixture-link-access" else { throw OIDCFailure.invalidIdentity }
            if url == "https://api.github.com/user" { return Data(#"{"id":123,"email":null}"#.utf8) }
            if url == "https://api.github.com/user/emails?per_page=100" {
                return Data(#"[{"email":"provider-email@example.test","primary":true,"verified":true}]"#.utf8)
            }
            throw OIDCFailure.invalidURL
        }
        return calls
    }

    private static func callback(_ app: Application, started: Started, session: String, provider: String? = nil,
                          browser: String? = nil, proof: String? = nil, suffix: String = "&code=fixture-link-code") async throws -> HTTPHeaders {
        var headers = HTTPHeaders()
        let target = provider ?? started.context.provider.rawValue, host = "console.fixture.invalid"
        try await app.test(.GET, "api/auth/social/\(target)/callback?state=\(started.state)\(suffix)", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: host)
            req.headers.cookie = Self.cookies(session: session, proved: started.proved, browser: browser, proof: proof)
        }, afterResponse: { res async in
            XCTAssertTrue([HTTPStatus.seeOther, .notFound].contains(res.status)); headers = res.headers
            if res.status == .seeOther { XCTAssertEqual(res.headers.first(name: "Referrer-Policy"), "no-referrer") }
        })
        return headers
    }

    private func google(_ app: Application, started: Started, validNonce: Bool) throws {
        guard case let .authorization(verifier, nonce) = started.context.payload else { throw OIDCFailure.invalidIdentity }
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048), primitives = try key.publicKey.getKeyPrimitives()
        let jwk = OIDCJWK(kty: "RSA", kid: "google-link-fixture", alg: "RS256",
            n: OIDCIdentity.base64(primitives.modulus), e: OIDCIdentity.base64(primitives.publicExponent))
        let now = Date().timeIntervalSince1970
        let claims: [String: Any] = ["iss": GoogleIdentity.issuer, "sub": "google-link-subject", "aud": "fixture-google",
            "iat": now, "exp": now + 300, "nonce": validNonce ? nonce : "wrong-link-nonce",
            "email": "provider-email@example.test", "email_verified": true]
        let header = try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "google-link-fixture"])
        let input = OIDCIdentity.base64(header) + "." + OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: claims))
        let signature = try key.signature(for: SHA256.hash(data: Data(input.utf8)), padding: .insecurePKCS1v1_5)
        let token = input + "." + OIDCIdentity.base64(signature.rawRepresentation)
        let body = try JSONSerialization.data(withJSONObject: ["id_token": token])
        let keys = try JSONEncoder().encode(OIDCJWKS(keys: [jwk])), origin = origin
        app.socialLoginTransport = .init { url, form, authorization in
            guard authorization == nil else { throw OIDCFailure.invalidIdentity }
            if url == "https://oauth2.googleapis.com/token" {
                guard form?["client_id"] == "fixture-google", form?["client_secret"] == "fixture-secret",
                      form?["code_verifier"] == verifier, form?["redirect_uri"] == origin + "/api/auth/social/google/callback" else { throw OIDCFailure.invalidIdentity }
                return body
            }
            if url == "https://www.googleapis.com/oauth2/v3/certs" { return keys }
            throw OIDCFailure.invalidURL
        }
    }

    func testExplicitLinkDoesNotMergeEmailAndAtomicallyRotatesAllSessions() async throws {
        try await withDB { app, tokens, user, session in
            let other = User(email: "provider-email@example.test", name: "Other")
            try await other.create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: tokens.generate().hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            let proved = try await self.prove(app, tokens: tokens, userID: try user.requireID(), session: session)
            let started = try await self.start(app, tokens: tokens, user: user, session: session, proved: proved)
            _ = self.github(app, starts: [started])
            let result = try await Self.callback(app, started: started, session: session)
            XCTAssertTrue(result.first(name: .location)?.contains("/ja/account?connection=linked") == true)
            let rotated = try XCTUnwrap(self.cookie(SessionCookie.name, result)); XCTAssertNotEqual(rotated, session)
            XCTAssertEqual(self.cookie("swr_account_proof", result), ""); XCTAssertEqual(self.cookie("swr_account_binding", result), "")
            let identity = try await SocialIdentity.query(on: app.db).first()
            XCTAssertEqual(identity?.$user.id, user.id); XCTAssertEqual(identity?.subject, "123")
            let users = try await User.query(on: app.db).count(), savedUser = try await User.find(user.requireID(), on: app.db)
            XCTAssertEqual(users, 2); XCTAssertEqual(savedUser?.email, "link-owner@example.test")
            let sessions = try await Session.query(on: app.db).filter(\.$user.$id == user.requireID()).all()
            XCTAssertEqual(sessions.count, 1); XCTAssertEqual(sessions.first?.tokenHash, tokens.hash(rotated))
            let challenges = try await AuthenticationChallenge.query(on: app.db).filter(\.$user.$id == user.requireID()).count()
            XCTAssertEqual(challenges, 0)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "account.identity.linked").count()
            XCTAssertEqual(audits, 1)
        }
    }

    func testOtherBrowserProviderAndProofCannotClaimTargetAndReplayCannotRotateAgain() async throws {
        try await withDB { app, tokens, user, session in
            let proved = try await self.prove(app, tokens: tokens, userID: try user.requireID(), session: session)
            let started = try await self.start(app, tokens: tokens, user: user, session: session, proved: proved)
            let calls = self.github(app, starts: [started])
            _ = try await Self.callback(app, started: started, session: session, browser: "different-browser")
            _ = try await Self.callback(app, started: started, session: session, provider: "google")
            _ = try await Self.callback(app, started: started, session: session, proof: "different-proof")
            let before = await calls.count(); XCTAssertEqual(before, 0)
            let success = try await Self.callback(app, started: started, session: session)
            XCTAssertNotNil(self.cookie(SessionCookie.name, success))
            let replay = try await Self.callback(app, started: started, session: session)
            XCTAssertNil(self.cookie(SessionCookie.name, replay))
            let after = await calls.count(); XCTAssertEqual(after, 3)
        }
    }

    func testForeignSubjectConflictAndCancellationPreserveCurrentCredentials() async throws {
        for cancel in [false, true] {
            try await withDB { app, tokens, user, session in
                let other = User(email: "provider-email@example.test", name: "Other")
                try await other.create(on: app.db)
                try await SocialIdentity(provider: .github, subject: "123", userID: other.requireID()).create(on: app.db)
                let proved = try await self.prove(app, tokens: tokens, userID: try user.requireID(), session: session)
                let started = try await self.start(app, tokens: tokens, user: user, session: session, proved: proved)
                let calls = self.github(app, starts: [started])
                let result = try await Self.callback(app, started: started, session: session,
                    suffix: cancel ? "&error=access_denied" : "&code=fixture-link-code")
                XCTAssertTrue(result.first(name: .location)?.contains("connection=" + (cancel ? "canceled" : "conflict")) == true)
                XCTAssertNil(self.cookie(SessionCookie.name, result)); XCTAssertTrue(result[.setCookie].isEmpty)
                let remaining = try await AuthenticationChallenge.query(on: app.db).filter(\.$user.$id == user.requireID()).all()
                XCTAssertEqual(remaining.count, 1); XCTAssertEqual(remaining.first?.tokenHash, tokens.hash(proved.proof))
                let identity = try await SocialIdentity.query(on: app.db).first()
                XCTAssertEqual(identity?.$user.id, other.id)
                let sessions = try await Session.query(on: app.db).count(); XCTAssertEqual(sessions, 1)
                let requestCount = await calls.count(); XCTAssertEqual(requestCount, cancel ? 0 : 3)
            }
        }
    }

    func testRevocationAndExpiryDuringProviderExchangeCannotInstallIdentity() async throws {
        for expire in [false, true] {
            try await withDB { app, tokens, user, session in
                let proved = try await self.prove(app, tokens: tokens, userID: try user.requireID(), session: session)
                let started = try await self.start(app, tokens: tokens, user: user, session: session, proved: proved)
                _ = self.github(app, starts: [started]) {
                    if expire { app.socialLoginClock = { Date(timeIntervalSince1970: Double(started.context.expiresAt)) } }
                    else { try await AuthenticationChallenge.query(on: app.db).filter(\.$user.$id == user.requireID()).delete() }
                }
                let result = try await Self.callback(app, started: started, session: session)
                XCTAssertNil(self.cookie(SessionCookie.name, result))
                XCTAssertTrue(result.first(name: .location)?.contains("connection=reauthentication-required") == true)
                let identities = try await SocialIdentity.query(on: app.db).count(); XCTAssertEqual(identities, 0)
                let sessions = try await Session.query(on: app.db).count(); XCTAssertEqual(sessions, 1)
            }
        }
    }

    func testConcurrentLinksOfOneSubjectHaveOnlyOneOwner() async throws {
        try await withDB { app, tokens, first, firstSession in
            let second = User(email: "second-link@example.test", name: "Second", passwordHash: first.passwordHash)
            try await second.create(on: app.db)
            let generated = tokens.generate()
            try await Session(userID: second.requireID(), tokenHash: generated.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            let firstProof = try await self.prove(app, tokens: tokens, userID: try first.requireID(), session: firstSession)
            let firstStart = try await self.start(app, tokens: tokens, user: first, session: firstSession, proved: firstProof)
            let secondProof = try await self.prove(app, tokens: tokens, userID: try second.requireID(), session: generated.plaintext)
            let secondStart = try await self.start(app, tokens: tokens, user: second, session: generated.plaintext, proved: secondProof)
            _ = self.github(app, starts: [firstStart, secondStart])
            async let a = Self.callback(app, started: firstStart, session: firstSession)
            async let b = Self.callback(app, started: secondStart, session: generated.plaintext)
            let replies = try await [a, b]
            XCTAssertEqual(replies.filter { $0.first(name: .location)?.contains("connection=linked") == true }.count, 1)
            XCTAssertEqual(replies.filter { $0.first(name: .location)?.contains("connection=conflict") == true }.count, 1)
            let identities = try await SocialIdentity.query(on: app.db).count(); XCTAssertEqual(identities, 1)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "account.identity.linked").count(); XCTAssertEqual(audits, 1)
        }
    }

    func testRequiredAuditFailureRollsBackLinkProofAndSessionRotation() async throws {
        try await withDB(rejectAudit: true) { app, tokens, user, session in
            let proved = try await self.prove(app, tokens: tokens, userID: try user.requireID(), session: session)
            let started = try await self.start(app, tokens: tokens, user: user, session: session, proved: proved)
            _ = self.github(app, starts: [started])
            let result = try await Self.callback(app, started: started, session: session)
            XCTAssertTrue(result.first(name: .location)?.contains("connection=failed") == true)
            XCTAssertTrue(result[.setCookie].isEmpty)
            let identities = try await SocialIdentity.query(on: app.db).count(); XCTAssertEqual(identities, 0)
            let sessions = try await Session.query(on: app.db).all(); XCTAssertEqual(sessions.count, 1)
            XCTAssertEqual(sessions.first?.tokenHash, tokens.hash(session))
            let proof = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(proved.proof)).first()
            XCTAssertNotNil(proof)
        }
    }

    func testGoogleTargetRequiresItsSignedNonceAndDoesNotVerifyLocalEmail() async throws {
        for validNonce in [false, true] {
            try await withDB { app, tokens, user, session in
                let proved = try await self.prove(app, tokens: tokens, userID: try user.requireID(), session: session, provider: .google)
                let started = try await self.start(app, tokens: tokens, user: user, session: session, proved: proved)
                try self.google(app, started: started, validNonce: validNonce)
                let result = try await Self.callback(app, started: started, session: session)
                XCTAssertTrue(result.first(name: .location)?.contains("connection=" + (validNonce ? "linked" : "failed")) == true)
                let identities = try await SocialIdentity.query(on: app.db).all()
                XCTAssertEqual(identities.count, validNonce ? 1 : 0)
                if validNonce { XCTAssertEqual(identities.first?.$user.id, user.id) }
                let verified = try await AccountEmailVerification.query(on: app.db).count(); XCTAssertEqual(verified, 0)
            }
        }
    }

    func testStartRequiresCSRFAndExactIntentAndRejectsAnExistingProviderConnection() async throws {
        try await withDB { app, tokens, user, session in
            let proved = try await self.prove(app, tokens: tokens, userID: try user.requireID(), session: session)
            for index in 0..<3 {
                if index == 2 {
                    try await SocialIdentity(provider: .github, subject: "999", userID: user.requireID()).create(on: app.db)
                }
                let intent = index == 1 ? AccountCredentialController.Intent(id: UUID(), kind: .link, target: "github", locale: "ja") : proved.intent
                try await app.test(.POST, "api/account/connections/github/start", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = Self.cookies(session: session, proved: proved)
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                    if index > 0 { req.addCSRF(hasher: tokens) }
                    try req.content.encode(intent)
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, index == 2 ? .conflict : .forbidden)
                    XCTAssertTrue(res.headers[.setCookie].isEmpty)
                    if index == 2 {
                        let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                        XCTAssertEqual(problem.type, "https://swiftregistry.io/problems/account-connection-conflict")
                    }
                })
            }
            let pending = try await AuthenticationChallenge.query(on: app.db).filter(\.$purpose == AccountChallengePurpose.socialLink.rawValue).count()
            let proof = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(proved.proof)).first()
            XCTAssertEqual(pending, 0); XCTAssertEqual(proof?.attempts, 0)
        }
    }
}
