import XCTVapor
import Fluent
import FluentPostgresDriver
import Foundation
import Crypto
import _CryptoExtras
import SQLKit
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif
@testable import RegistryAPI
@testable import RegistryCore

final class SocialLoginDBTests: XCTestCase {
    private let host = "console.fixture.invalid"
    private let origin = "https://console.fixture.invalid"
    private actor Calls {
        private var value = 0
        func record() { value += 1 }
        func count() -> Int { value }
    }
    private struct Started: Sendable { let state: String; let binding: String; let context: SocialLoginContext }
    private struct Reply { let status: HTTPStatus; let headers: HTTPHeaders }

    private func withDB(environment: Environment = .testing, _ body: (Application, TokenHasher) async throws -> Void) async throws {
        guard Environment.get("RUN_DB_INTEGRATION_TESTS") == "1", let url = Environment.get("DATABASE_URL") else {
            throw XCTSkip("Disposable social login PostgreSQL tests are not enabled")
        }
        let app = try await Application.make(environment)
        let originalSignup = Environment.get("SIGNUP_ENABLED")
        setenv("SIGNUP_ENABLED", environment == .production ? "false" : "true", 1)
        defer {
            if let originalSignup { setenv("SIGNUP_ENABLED", originalSignup, 1) }
            else { unsetenv("SIGNUP_ENABLED") }
        }
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "social-login-fixture")
            app.tokenHasher = tokens; app.passwordHasher = BcryptPasswordHasher(cost: 4)
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: origin)!)
            configureSessionStore(app)
            app.userDirectoryFactory = { FluentUserDirectory(database: $0.db) }
            for provider in SocialLoginProvider.allCases {
                app.socialLoginClients[provider] = try SocialLoginClient(provider: provider, clientID: "fixture-" + provider.rawValue, secret: "fixture-secret", tokens: tokens)
            }
            RegistryRouting.installProblemRenderer(app); try app.register(collection: AuthController())
            try await body(app, tokens)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }

    private func cookie(_ name: String, from headers: HTTPHeaders) -> String? {
        let prefix = name + "="
        return headers[.setCookie].first { $0.hasPrefix(prefix) }?.split(separator: ";", maxSplits: 1).first.map { String($0.dropFirst(prefix.count)) }
    }
    private func start(_ app: Application, tokens: TokenHasher, provider: SocialLoginProvider = .github, locale: String = "ko", returnTo: String? = nil) async throws -> Started {
        var authorization: String?, binding: String?
        let production = app.environment == .production
        try await app.test(.POST, "api/auth/social/\(provider.rawValue)/start", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            try req.content.encode(SocialLoginController.Start(locale: locale, returnTo: returnTo))
            req.addCSRF(hasher: tokens, production: production)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            authorization = try res.content.decode(SocialLoginController.Authorization.self).authorizationURL
            binding = self.cookie(production ? "__Host-swr_social" : "swr_social", from: res.headers)
            XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            XCTAssertEqual(res.headers.first(name: "Referrer-Policy"), "no-referrer")
        })
        let url = try XCTUnwrap(authorization), query = try XCTUnwrap(URLComponents(string: url)?.queryItems)
        let state = try XCTUnwrap(query.first { $0.name == "state" }?.value)
        let row = try await SocialLoginAttempt.query(on: app.db).filter(\.$stateHash == tokens.hash(state)).first()
        let saved = try XCTUnwrap(row), client = try XCTUnwrap(app.socialLoginClients[provider])
        let context = try SocialLoginContext.open(saved.context, origin: origin, revision: client.revision, tokens: tokens, attemptID: saved.requireID(), provider: provider)
        XCTAssertEqual(query.first { $0.name == "code_challenge_method" }?.value, "S256")
        XCTAssertEqual(query.first { $0.name == "code_challenge" }?.value, OIDCIdentity.challenge(context.verifier))
        XCTAssertEqual(query.first { $0.name == "redirect_uri" }?.value, origin + "/api/auth/social/\(provider.rawValue)/callback")
        if provider == .google { XCTAssertEqual(query.first { $0.name == "nonce" }?.value, context.nonce) }
        XCTAssertFalse(url.contains("fixture_invitation"))
        return Started(state: state, binding: try XCTUnwrap(binding), context: context)
    }
    private func stub(_ app: Application, started: Started, id: Int = 123, email: String = "social@example.test",
                      afterExchange: @escaping @Sendable () -> Void = {}) throws -> Calls {
        let calls = Calls(), profile = try JSONSerialization.data(withJSONObject: ["id": id, "email": NSNull()])
        let emails = try JSONSerialization.data(withJSONObject: [["email": email, "primary": true, "verified": true]])
        let callbackOrigin = origin
        app.socialLoginTransport = .init { url, form, authorization in
            await calls.record()
            if url == "https://github.com/login/oauth/access_token" {
                guard form?["client_id"] == "fixture-github", form?["client_secret"] == "fixture-secret",
                      form?["code_verifier"] == started.context.verifier,
                      form?["redirect_uri"] == callbackOrigin + "/api/auth/social/github/callback" else { throw OIDCFailure.invalidIdentity }
                afterExchange()
                return Data(#"{"access_token":"fixture-access-token","token_type":"bearer"}"#.utf8)
            }
            guard authorization == "Bearer fixture-access-token" else { throw OIDCFailure.invalidIdentity }
            if url == "https://api.github.com/user" { return profile }
            if url == "https://api.github.com/user/emails?per_page=100" { return emails }
            throw OIDCFailure.invalidURL
        }
        return calls
    }
    private func callback(_ app: Application, started: Started, provider: String = "github", binding: String? = nil, suffix: String = "&code=fixture-code") async throws -> Reply {
        var reply: Reply?
        try await app.test(.GET, "api/auth/social/\(provider)/callback?state=\(started.state)\(suffix)", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.cookie = [app.environment == .production ? "__Host-swr_social" : "swr_social": .init(string: binding ?? started.binding)]
        }, afterResponse: { res async throws in
            reply = Reply(status: res.status, headers: res.headers)
            XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            XCTAssertEqual(res.headers.first(name: "Referrer-Policy"), "no-referrer")
        })
        return try XCTUnwrap(reply)
    }

    func testSignupAndStateReplayDoNotGrantOrganizationOrEmailTrust() async throws {
        try await withDB { app, tokens in
            let started = try await self.start(app, tokens: tokens, locale: "ja", returnTo: "/ja/invite#token=fixture_invitation")
            let calls = try self.stub(app, started: started)
            let first = try await self.callback(app, started: started)
            XCTAssertEqual(first.status, .seeOther)
            XCTAssertEqual(first.headers.first(name: .location), self.origin + "/ja/invite#token=fixture_invitation")
            XCTAssertNotNil(self.cookie(SessionCookie.name, from: first.headers))
            let sessions = try await Session.query(on: app.db).count(), users = try await User.query(on: app.db).count()
            let memberships = try await Membership.query(on: app.db).count(), verified = try await AccountEmailVerification.query(on: app.db).count()
            XCTAssertEqual(sessions, 1); XCTAssertEqual(users, 1); XCTAssertEqual(memberships, 0); XCTAssertEqual(verified, 0)
            let replay = try await self.callback(app, started: started)
            XCTAssertTrue(replay.headers.first(name: .location)?.hasSuffix("/ko/login?social=failed") == true)
            let count = try await Session.query(on: app.db).count(), requests = await calls.count()
            XCTAssertEqual(count, 1); XCTAssertEqual(requests, 3)
        }
    }

    func testOtherBrowserProviderAndDuplicateQueryCannotRedeemState() async throws {
        try await withDB { app, tokens in
            let started = try await self.start(app, tokens: tokens), calls = try self.stub(app, started: started)
            _ = try await self.callback(app, started: started, binding: "another-browser")
            _ = try await self.callback(app, started: started, provider: "google")
            _ = try await self.callback(app, started: started, suffix: "&code=first&code=second")
            let attempts = try await SocialLoginAttempt.query(on: app.db).count(), requests = await calls.count()
            XCTAssertEqual(attempts, 1); XCTAssertEqual(requests, 0)
            let valid = try await self.callback(app, started: started)
            XCTAssertEqual(valid.headers.first(name: .location), self.origin + "/ko/dashboard")
        }
    }

    func testEmailCollisionNeverLinksAnExistingAccount() async throws {
        try await withDB { app, tokens in
            try await User(email: "social@example.test", name: "Existing").create(on: app.db)
            let started = try await self.start(app, tokens: tokens)
            _ = try self.stub(app, started: started)
            let response = try await self.callback(app, started: started)
            XCTAssertEqual(response.headers.first(name: .location), self.origin + "/ko/login?social=failed")
            let identities = try await SocialIdentity.query(on: app.db).count(), sessions = try await Session.query(on: app.db).count()
            let users = try await User.query(on: app.db).count()
            XCTAssertEqual(identities, 0); XCTAssertEqual(sessions, 0); XCTAssertEqual(users, 1)
        }
    }

    func testClosedSignupStillAllowsLinkedSubjectWithoutChangingLocalEmail() async throws {
        try await withDB(environment: .production) { app, tokens in
            let user = User(email: "linked@example.test", name: "Linked")
            try await user.create(on: app.db)
            try await SocialIdentity(provider: .github, subject: "123", userID: user.requireID()).create(on: app.db)
            let first = try await self.start(app, tokens: tokens)
            _ = try self.stub(app, started: first)
            let success = try await self.callback(app, started: first)
            XCTAssertEqual(success.headers.first(name: .location), self.origin + "/ko/dashboard")
            let second = try await self.start(app, tokens: tokens)
            _ = try self.stub(app, started: second, id: 999)
            let denied = try await self.callback(app, started: second)
            XCTAssertEqual(denied.headers.first(name: .location), self.origin + "/ko/login?social=failed")
            let users = try await User.query(on: app.db).count(), sessions = try await Session.query(on: app.db).count()
            let saved = try await User.find(user.requireID(), on: app.db)
            XCTAssertEqual(users, 1); XCTAssertEqual(sessions, 1); XCTAssertEqual(saved?.email, "linked@example.test")
        }
    }

    func testCancellationConsumesStateWithoutCallingProvider() async throws {
        try await withDB { app, tokens in
            let started = try await self.start(app, tokens: tokens, locale: "en"), calls = try self.stub(app, started: started)
            let response = try await self.callback(app, started: started, suffix: "&error=access_denied&error_description=ignored")
            XCTAssertEqual(response.headers.first(name: .location), self.origin + "/en/login?social=canceled")
            let attempts = try await SocialLoginAttempt.query(on: app.db).count(), requests = await calls.count()
            XCTAssertEqual(attempts, 0); XCTAssertEqual(requests, 0)
        }
    }

    func testExpiryDuringProviderRequestCannotIssueSession() async throws {
        try await withDB { app, tokens in
            let started = try await self.start(app, tokens: tokens), future = Date().addingTimeInterval(601)
            _ = try self.stub(app, started: started, afterExchange: { app.socialLoginClock = { future } })
            let response = try await self.callback(app, started: started)
            XCTAssertEqual(response.headers.first(name: .location), self.origin + "/ko/login?social=failed")
            let attempts = try await SocialLoginAttempt.query(on: app.db).count(), sessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(attempts, 0); XCTAssertEqual(sessions, 0)
        }
    }

    func testClientRotationRejectsOutstandingAttemptBeforeNetwork() async throws {
        try await withDB { app, tokens in
            let started = try await self.start(app, tokens: tokens), calls = try self.stub(app, started: started)
            app.socialLoginClients[.github] = try SocialLoginClient(provider: .github, clientID: "fixture-github", secret: "rotated-fixture-secret", tokens: tokens)
            _ = try await self.callback(app, started: started)
            let requests = await calls.count(), sessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(requests, 0); XCTAssertEqual(sessions, 0)
        }
    }

    private func linkedTOTPUser(_ app: Application, tokens: TokenHasher) async throws -> (User, Data) {
        let user = User(email: "linked@example.test", name: "Linked")
        try await user.create(on: app.db)
        try await SocialIdentity(provider: .github, subject: "123", userID: user.requireID()).create(on: app.db)
        let secret = TOTP.newSecret(), row = UserTOTP()
        row.$user.id = try user.requireID(); row.encryptedSecret = try tokens.sealTOTP(secret, userID: user.requireID())
        row.confirmedAt = Date(); row.lastUsedStep = nil; row.lockedUntil = nil
        try await row.create(on: app.db)
        return (user, secret)
    }

    func testLinkedSocialAccountMustCompleteLocalMFAAndCannotReplayIt() async throws {
        try await withDB { app, tokens in
            let (user, secret) = try await self.linkedTOTPUser(app, tokens: tokens)
            let started = try await self.start(app, tokens: tokens)
            _ = try self.stub(app, started: started)
            let response = try await self.callback(app, started: started)
            XCTAssertTrue(response.headers.first(name: .location)?.hasSuffix("/ko/login?social=totp") == true)
            let pending = try XCTUnwrap(self.cookie("swr_2fa", from: response.headers))
            let before = try await Session.query(on: app.db).count()
            XCTAssertEqual(before, 0)
            let now = Date(), code = TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30))
            let store = AccountSecurityStore(database: app.db, tokens: tokens)
            let actor = try await store.finishPending(token: pending, code: code, recoveryCode: nil, sessionHash: tokens.generate().hash, now: now)
            XCTAssertEqual(actor?.userID, try user.requireID())
            let replay = try await store.finishPending(token: pending, code: code, recoveryCode: nil, sessionHash: tokens.generate().hash, now: now)
            XCTAssertNil(replay)
            let after = try await Session.query(on: app.db).count()
            XCTAssertEqual(after, 1)
        }
    }

    func testEnforcedSSOAddedDuringMFACannotBecomeOwnerEmergencyLogin() async throws {
        try await withDB { app, tokens in
            let (user, secret) = try await self.linkedTOTPUser(app, tokens: tokens)
            let started = try await self.start(app, tokens: tokens)
            _ = try self.stub(app, started: started)
            let response = try await self.callback(app, started: started)
            let pending = try XCTUnwrap(self.cookie("swr_2fa", from: response.headers))
            let org = try Organization(name: "Social policy", slug: "social-policy")
            try await org.create(on: app.db)
            try await Membership(userID: user.requireID(), organizationID: org.requireID(), role: .owner).create(on: app.db)
            let config = OrganizationSSO()
            config.$organization.id = try org.requireID(); config.protocolName = "oidc"; config.enabled = true; config.enforced = true
            config.issuer = "https://idp.fixture.invalid"; config.clientID = "fixture-client"
            config.discoveryURL = "https://idp.fixture.invalid/discovery"; config.allowedDomains = ["example.test"]; config.revision = UUID()
            try await config.create(on: app.db)
            let now = Date(), code = TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30))
            let actor = try await AccountSecurityStore(database: app.db, tokens: tokens).finishPending(token: pending, code: code,
                recoveryCode: nil, sessionHash: tokens.generate().hash, now: now)
            XCTAssertNil(actor)
            let sessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(sessions, 0)
        }
    }

    private func googleStub(_ app: Application, started: Started, nonce: String? = nil) throws {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048), primitives = try key.publicKey.getKeyPrimitives()
        let jwk = OIDCJWK(kty: "RSA", kid: "google-fixture", alg: "RS256", n: OIDCIdentity.base64(primitives.modulus), e: OIDCIdentity.base64(primitives.publicExponent))
        let now = Date().timeIntervalSince1970
        let claims: [String: Any] = ["iss": GoogleIdentity.issuer, "sub": "google-stable-subject", "aud": "fixture-google",
                                     "iat": now, "exp": now + 300, "nonce": nonce ?? started.context.nonce,
                                     "email": "google@example.test", "email_verified": true]
        let header = try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "google-fixture"])
        let input = OIDCIdentity.base64(header) + "." + OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: claims))
        let signature = try key.signature(for: SHA256.hash(data: Data(input.utf8)), padding: .insecurePKCS1v1_5)
        let token = input + "." + OIDCIdentity.base64(signature.rawRepresentation)
        let tokenData = try JSONSerialization.data(withJSONObject: ["id_token": token])
        let keys = try JSONEncoder().encode(OIDCJWKS(keys: [jwk])), callbackOrigin = origin
        app.socialLoginTransport = .init { url, form, authorization in
            guard authorization == nil else { throw OIDCFailure.invalidIdentity }
            if url == "https://oauth2.googleapis.com/token" {
                guard form?["client_id"] == "fixture-google", form?["client_secret"] == "fixture-secret",
                      form?["code_verifier"] == started.context.verifier,
                      form?["redirect_uri"] == callbackOrigin + "/api/auth/social/google/callback" else { throw OIDCFailure.invalidIdentity }
                return tokenData
            }
            if url == "https://www.googleapis.com/oauth2/v3/certs" { return keys }
            throw OIDCFailure.invalidURL
        }
    }

    func testGoogleSignedIdentitySucceedsAndMismatchedNonceCannotIssueAnotherSession() async throws {
        try await withDB { app, tokens in
            let first = try await self.start(app, tokens: tokens, provider: .google)
            try self.googleStub(app, started: first)
            let success = try await self.callback(app, started: first, provider: "google")
            XCTAssertEqual(success.headers.first(name: .location), self.origin + "/ko/dashboard")
            let second = try await self.start(app, tokens: tokens, provider: .google)
            try self.googleStub(app, started: second, nonce: "wrong-nonce")
            let denied = try await self.callback(app, started: second, provider: "google")
            XCTAssertEqual(denied.headers.first(name: .location), self.origin + "/ko/login?social=failed")
            let sessions = try await Session.query(on: app.db).count(), identities = try await SocialIdentity.query(on: app.db).all()
            XCTAssertEqual(sessions, 1); XCTAssertEqual(identities.count, 1)
            XCTAssertEqual(identities.first?.provider, .google)
            XCTAssertEqual(identities.first?.issuer, GoogleIdentity.issuer)
        }
    }

    func testStartRequiresCSRFAndRejectsRetiringHost() async throws {
        try await withDB { app, tokens in
            try await app.test(.POST, "api/auth/social/github/start", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host)
                try req.content.encode(SocialLoginController.Start(locale: "ko", returnTo: nil))
            }, afterResponse: { res async throws in XCTAssertEqual(res.status, .forbidden) })
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: self.origin)!,
                legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: Date().addingTimeInterval(300))
            try await app.test(.POST, "api/auth/social/github/start", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: "app.fixture.invalid")
                try req.content.encode(SocialLoginController.Start(locale: "ko", returnTo: nil))
                req.addCSRF(hasher: tokens, production: false)
                req.headers.replaceOrAdd(name: .origin, value: "https://app.fixture.invalid")
            }, afterResponse: { res async throws in XCTAssertTrue([HTTPStatus.forbidden, .conflict].contains(res.status)) })
            let attempts = try await SocialLoginAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
        }
    }

    func testStartRejectsInvalidLocaleOrReturnBeforeCreatingState() async throws {
        try await withDB { app, tokens in
            for body in [SocialLoginController.Start(locale: "xx", returnTo: nil),
                         SocialLoginController.Start(locale: "ko", returnTo: "https://attacker.invalid"),
                         SocialLoginController.Start(locale: "ko", returnTo: "/ja/invite#token=fixture")] {
                try await app.test(.POST, "api/auth/social/github/start", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    try req.content.encode(body)
                    req.addCSRF(hasher: tokens, production: false)
                }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
            }
            let attempts = try await SocialLoginAttempt.query(on: app.db).count()
            XCTAssertEqual(attempts, 0)
        }
    }

    func testAuditFailureCannotCommitSignupOrSessionAndDoesNotReviveState() async throws {
        try await withDB { app, tokens in
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let started = try await self.start(app, tokens: tokens)
            _ = try self.stub(app, started: started)
            try await sql.raw("""
                CREATE FUNCTION social_login_fixture_audit_failure() RETURNS trigger AS $$
                BEGIN RAISE EXCEPTION 'synthetic audit failure'; END;
                $$ LANGUAGE plpgsql
                """).run()
            do {
                try await sql.raw("CREATE TRIGGER social_login_fixture_audit_failure BEFORE INSERT ON audit_events FOR EACH ROW EXECUTE FUNCTION social_login_fixture_audit_failure()").run()
                let response = try await self.callback(app, started: started)
                XCTAssertEqual(response.status, .internalServerError)
                XCTAssertNil(self.cookie(SessionCookie.name, from: response.headers))
                let users = try await User.query(on: app.db).count(), sessions = try await Session.query(on: app.db).count()
                let identities = try await SocialIdentity.query(on: app.db).count(), attempts = try await SocialLoginAttempt.query(on: app.db).count()
                XCTAssertEqual(users, 0); XCTAssertEqual(sessions, 0); XCTAssertEqual(identities, 0); XCTAssertEqual(attempts, 0)
                try await sql.raw("DROP TRIGGER social_login_fixture_audit_failure ON audit_events").run()
                try await sql.raw("DROP FUNCTION social_login_fixture_audit_failure()").run()
            } catch {
                try? await sql.raw("DROP TRIGGER IF EXISTS social_login_fixture_audit_failure ON audit_events").run()
                try? await sql.raw("DROP FUNCTION social_login_fixture_audit_failure()").run()
                throw error
            }
        }
    }
}
