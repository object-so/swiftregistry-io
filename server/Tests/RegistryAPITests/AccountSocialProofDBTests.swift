import XCTVapor
import Fluent
import FluentPostgresDriver
import RegistryCore
@testable import RegistryAPI

final class AccountSocialProofDBTests: XCTestCase {
    private let host = "console.fixture.invalid", origin = "https://console.fixture.invalid"
    private actor Calls {
        var value = 0
        func record() { value += 1 }
        func count() -> Int { value }
    }
    private struct Started: Sendable {
        let state: String
        let browser: String
        let intent: AccountCredentialController.Intent
        let context: AccountSocialProofContext
    }

    private func withDB(_ body: (Application, TokenHasher, User, String) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable social proof PostgreSQL tests are not enabled.") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "account-social-proof-fixture"), session = tokens.generate()
            app.tokenHasher = tokens; app.passwordHasher = BcryptPasswordHasher(cost: 4)
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: origin)!)
            configureSessionStore(app); RegistryRouting.installProblemRenderer(app)
            for provider in SocialLoginProvider.allCases {
                app.socialLoginClients[provider] = try SocialLoginClient(provider: provider, clientID: "fixture-" + provider.rawValue,
                    secret: "fixture-secret", tokens: tokens)
            }
            try app.register(collection: AccountSocialProofController())
            app.get("api", "auth", "social", ":provider", "callback") { req async throws -> Response in
                guard let response = try await AccountSocialProofController().callbackIfPresent(req) else { throw Abort(.notFound) }
                return response
            }
            let user = User(email: "account-social@example.test", name: "Fixture")
            try await user.create(on: app.db)
            try await SocialIdentity(provider: .github, subject: "123", userID: user.requireID()).create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            try await body(app, tokens, user, session.plaintext)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }

    private func cookie(_ name: String, _ headers: HTTPHeaders) -> String? {
        let prefix = name + "="
        return headers[.setCookie].first { $0.hasPrefix(prefix) }?.split(separator: ";", maxSplits: 1).first.map { String($0.dropFirst(prefix.count)) }
    }

    private func start(_ app: Application, _ tokens: TokenHasher, _ user: User, _ session: String) async throws -> Started {
        let intent = AccountCredentialController.Intent(id: UUID(), kind: .link, target: "google", locale: "ja")
        var authorization: String?, browser: String?
        try await app.test(.POST, "api/account/reauth/social/github", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.cookie = [SessionCookie.name: .init(string: session)]
            req.addCSRF(hasher: tokens); try req.content.encode(intent)
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            authorization = try res.content.decode(SocialLoginController.Authorization.self).authorizationURL
            browser = self.cookie("swr_account_binding", res.headers)
            XCTAssertNil(self.cookie(SessionCookie.name, res.headers))
        })
        let query = try XCTUnwrap(URLComponents(string: XCTUnwrap(authorization))?.queryItems)
        let state = try XCTUnwrap(query.first { $0.name == "state" }?.value)
        let saved = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(state)).first()
        let row = try XCTUnwrap(saved)
        let data = try tokens.openAccountChallenge(XCTUnwrap(row.context), challengeID: row.requireID(), userID: user.requireID(), purpose: .socialReauthentication)
        let context = try JSONDecoder().decode(AccountSocialProofContext.self, from: data)
        guard case let .authorization(verifier, _) = context.payload else { throw Abort(.internalServerError) }
        XCTAssertEqual(query.first { $0.name == "code_challenge" }?.value, OIDCIdentity.challenge(verifier))
        return Started(state: state, browser: try XCTUnwrap(browser), intent: intent, context: context)
    }

    private func stub(_ app: Application, started: Started, subject: Int = 123,
                      afterExchange: @escaping @Sendable () async throws -> Void = {}) -> Calls {
        let calls = Calls(), origin = origin
        app.socialLoginTransport = .init { url, form, authorization in
            await calls.record()
            if url == "https://github.com/login/oauth/access_token" {
                guard case let .authorization(verifier, _) = started.context.payload,
                      form?["code_verifier"] == verifier, form?["client_id"] == "fixture-github",
                      form?["redirect_uri"] == origin + "/api/auth/social/github/callback" else { throw OIDCFailure.invalidIdentity }
                try await afterExchange()
                return Data(#"{"access_token":"fixture-access","token_type":"bearer"}"#.utf8)
            }
            guard authorization == "Bearer fixture-access" else { throw OIDCFailure.invalidIdentity }
            if url == "https://api.github.com/user" { return try JSONSerialization.data(withJSONObject: ["id": subject]) }
            if url == "https://api.github.com/user/emails?per_page=100" {
                return Data(#"[{"email":"account-social@example.test","primary":true,"verified":true}]"#.utf8)
            }
            throw OIDCFailure.invalidURL
        }
        return calls
    }

    private func callback(_ app: Application, started: Started, session: String,
                          browser: String? = nil, provider: String = "github") async throws -> HTTPHeaders {
        var headers = HTTPHeaders()
        try await app.test(.GET, "api/auth/social/\(provider)/callback?state=\(started.state)&code=fixture-code", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_binding": .init(string: browser ?? started.browser)]
        }, afterResponse: { res async in
            XCTAssertTrue([HTTPStatus.seeOther, .notFound].contains(res.status))
            headers = res.headers
            XCTAssertNil(self.cookie(SessionCookie.name, res.headers))
        })
        return headers
    }

    func testOwnedSubjectIssuesAccountProofWithoutLoginOrSignupAndCannotReplay() async throws {
        try await withDB { app, tokens, user, session in
            let started = try await self.start(app, tokens, user, session), calls = self.stub(app, started: started)
            let response = try await self.callback(app, started: started, session: session)
            XCTAssertTrue(response.first(name: .location)?.contains("/ja/account?reauth=ready") == true)
            XCTAssertNotNil(self.cookie("swr_account_proof", response))
            let users = try await User.query(on: app.db).count(), sessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(users, 1); XCTAssertEqual(sessions, 1)
            let replay = try await self.callback(app, started: started, session: session)
            XCTAssertNil(self.cookie("swr_account_proof", replay))
            let requests = await calls.count(); XCTAssertEqual(requests, 3)
        }
    }

    func testWrongBrowserProviderAndUnlinkedSubjectCannotProveEmailOwner() async throws {
        try await withDB { app, tokens, user, session in
            let started = try await self.start(app, tokens, user, session), calls = self.stub(app, started: started, subject: 999)
            _ = try await self.callback(app, started: started, session: session, browser: "another-browser")
            _ = try await self.callback(app, started: started, session: session, provider: "google")
            let before = await calls.count(); XCTAssertEqual(before, 0)
            let response = try await self.callback(app, started: started, session: session)
            XCTAssertTrue(response.first(name: .location)?.contains("reauth=failed") == true)
            XCTAssertNil(self.cookie("swr_account_proof", response))
            let users = try await User.query(on: app.db).count(), identities = try await SocialIdentity.query(on: app.db).count()
            let proofs = try await AuthenticationChallenge.query(on: app.db).filter(\.$purpose == AccountChallengePurpose.proof.rawValue).count()
            XCTAssertEqual(users, 1); XCTAssertEqual(identities, 1); XCTAssertEqual(proofs, 0)
        }
    }

    func testRevokedAttemptDuringProviderExchangeCannotIssueProof() async throws {
        try await withDB { app, tokens, user, session in
            let started = try await self.start(app, tokens, user, session)
            _ = self.stub(app, started: started) {
                try await AuthenticationChallenge.query(on: app.db).delete()
            }
            let response = try await self.callback(app, started: started, session: session)
            XCTAssertTrue(response.first(name: .location)?.contains("reauth=failed") == true)
            XCTAssertNil(self.cookie("swr_account_proof", response))
            let proofs = try await AuthenticationChallenge.query(on: app.db).count()
            XCTAssertEqual(proofs, 0)
        }
    }

    func testEnrolledAuthenticatorMustCompleteBeforeAccountProofIsIssued() async throws {
        try await withDB { app, tokens, user, session in
            let secret = TOTP.newSecret(), factor = UserTOTP(), now = Date()
            factor.$user.id = try user.requireID(); factor.confirmedAt = now
            factor.encryptedSecret = try tokens.sealTOTP(secret, userID: user.requireID())
            try await factor.create(on: app.db)
            app.socialLoginClock = { now }
            let started = try await self.start(app, tokens, user, session)
            _ = self.stub(app, started: started)
            let callback = try await self.callback(app, started: started, session: session)
            XCTAssertTrue(callback.first(name: .location)?.contains("reauth=mfa") == true)
            XCTAssertNil(self.cookie("swr_account_proof", callback))
            let before = try await AuthenticationChallenge.query(on: app.db).filter(\.$purpose == AccountChallengePurpose.proof.rawValue).count()
            XCTAssertEqual(before, 0)
            let time = now.addingTimeInterval(60)
            app.socialLoginClock = { time }
            try await app.test(.POST, "api/account/reauth/mfa", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host)
                req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_binding": .init(string: started.browser)]
                req.addCSRF(hasher: tokens)
                try req.content.encode(AccountSocialProofController.MFA(intentID: started.intent.id,
                    code: TOTP.code(secret: secret, step: Int64(time.timeIntervalSince1970 / 30)), recoveryCode: nil))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let ready = try res.content.decode(AccountCredentialController.Ready.self)
                XCTAssertEqual(ready.intentID, started.intent.id)
                XCTAssertLessThanOrEqual(ready.expiresAt.timeIntervalSince1970, Double(started.context.expiresAt))
                XCTAssertNotNil(self.cookie("swr_account_proof", res.headers))
                XCTAssertNil(self.cookie(SessionCookie.name, res.headers))
            })
            let pending = try await AuthenticationChallenge.query(on: app.db)
                .filter(\.$purpose == AccountChallengePurpose.socialReauthentication.rawValue).count()
            XCTAssertEqual(pending, 0)
        }
    }
}
