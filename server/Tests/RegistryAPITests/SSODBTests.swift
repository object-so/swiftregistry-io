import XCTVapor
import Fluent
import FluentPostgresDriver
import Crypto
@testable import RegistryAPI
@testable import RegistryCore

/// Opt-in disposable DB only. HTTP sessions use real time; pure JWT assertions inject a fixed clock.
final class SSODBTests: XCTestCase {
    private func withDB(_ body: (Application, Organization, User) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable SSO PostgreSQL tests are not enabled") }
        let app = try await Application.make(.testing)
        app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            app.ssoCallbackOverride = "http://127.0.0.1:8080/api/sso/callback"
            app.tokenHasher = try TokenHasher(pepper: "sso-fixture")
            app.passwordHasher = BcryptPasswordHasher(cost: 4); configureSessionStore(app)
            app.userDirectoryFactory = { req in FluentUserDirectory(database: req.db) }
            RegistryRouting.installProblemRenderer(app); try app.register(collection: AuthController())
            let org = try Organization(name: "SSO", slug: "sso-test")
            try await org.create(on: app.db)
            let owner = User(email: "owner@example.com", name: "Owner", passwordHash: try await BcryptPasswordHasher(cost: 4).hash("fixture-password"))
            try await owner.create(on: app.db)
            try await Membership(userID: owner.requireID(), organizationID: org.requireID(), role: .owner).create(on: app.db)
            try await OrganizationSubscription(organizationID: org.requireID(), tier: .enterprise, customerKey: String(repeating: "x", count: 24), currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(3600)).create(on: app.db)
            let config = OrganizationSSO()
            config.$organization.id = try org.requireID(); config.protocolName = "oidc"; config.enabled = true; config.enforced = false
            config.issuer = "https://idp.example.com"; config.discoveryURL = "https://idp.example.com/discovery"; config.clientID = "registry"
            config.verifiedDomain = "example.com"
            config.allowedDomains = ["example.com"]; config.revision = UUID()
            config.clientSecret = try app.tokenHasher!.sealSSO(Data("client-secret-fixture".utf8), organizationID: org.requireID())
            try await config.create(on: app.db)
            try await body(app, org, owner)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }
    private func attempt(_ app: Application, org: Organization, binding: String = "browser-binding") async throws -> (SSOAttempt, String) {
        let tokens = try XCTUnwrap(app.tokenHasher), state = tokens.generate()
        let savedConfig = try await OrganizationSSO.query(on: app.db).first()
        let config = try XCTUnwrap(savedConfig)
        let row = SSOAttempt(); row.$organization.id = try org.requireID(); row.revision = config.revision
        row.stateHash = state.hash; row.bindingHash = tokens.hash(binding); row.nonce = "nonce-fixture"
        row.verifier = try tokens.sealSSO(Data(String(repeating: "v", count: 43).utf8), organizationID: org.requireID())
        row.expiresAt = Date().addingTimeInterval(600); try await row.create(on: app.db)
        return (row, state.plaintext)
    }
    private func stub(_ app: Application, claims: [String: String] = [:], omitPKCE: Bool = false, forged: Bool = false) {
        let key = P256.Signing.PrivateKey(), raw = key.publicKey.x963Representation
        app.oidcTransport = .init { url, form, authorization in
            if url.hasSuffix("discovery") {
                return try JSONEncoder().encode(OIDCDiscovery(issuer: "https://idp.example.com", authorization_endpoint: "https://idp.example.com/authorize", token_endpoint: "https://idp.example.com/token", jwks_uri: "https://idp.example.com/jwks", response_types_supported: ["code"], code_challenge_methods_supported: ["S256"]))
            }
            if url.hasSuffix("jwks") {
                return try JSONEncoder().encode(OIDCJWKS(keys: [OIDCJWK(kty: "EC", kid: "fixture", alg: "ES256", crv: "P-256", x: OIDCIdentity.base64(raw.subdata(in: 1..<33)), y: OIDCIdentity.base64(raw.subdata(in: 33..<65)))]))
            }
            guard !omitPKCE, form?["code_verifier"] == String(repeating: "v", count: 43), authorization == "Basic " + Data("registry:client-secret-fixture".utf8).base64EncodedString() else { throw OIDCFailure.invalidIdentity }
            var payload: [String: Any] = ["iss": "https://idp.example.com", "sub": claims["sub"] ?? "subject", "aud": claims["aud"] ?? "registry", "exp": Date().timeIntervalSince1970 + 300, "iat": Date().timeIntervalSince1970,
                                          "nonce": claims["nonce"] ?? "nonce-fixture", "email": claims["email"] ?? "jit@example.com", "email_verified": claims["verified"] != "false"]
            if claims["verified"] == "missing" { payload.removeValue(forKey: "email_verified") }
            if claims["verified"] == "string" { payload["email_verified"] = "true" }
            if claims["sub"] == "missing" { payload.removeValue(forKey: "sub") }
            if claims["expired"] == "true" { payload["exp"] = 0 }
            let header = OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": "fixture"]))
            let input = header + "." + OIDCIdentity.base64(try JSONSerialization.data(withJSONObject: payload))
            let signer = forged ? P256.Signing.PrivateKey() : key
            let token = input + "." + OIDCIdentity.base64(try signer.signature(for: Data(input.utf8)).rawRepresentation)
            return try JSONSerialization.data(withJSONObject: ["id_token": token])
        }
    }
    func testJITRequiresVerifiedDomainAndPasswordResetRemovesLinkedIdentity() async throws {
        try await withDB { app, org, owner in
            self.stub(app)
            let saved = try await OrganizationSSO.query(on: app.db).first()
            let config = try XCTUnwrap(saved)
            for domain in [nil, "other.example.com"] as [String?] {
                config.verifiedDomain = domain; try await config.update(on: app.db)
                let (_, state) = try await self.attempt(app, org: org)
                try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in
                    req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
                }, afterResponse: { res async throws in XCTAssertEqual(res.status, .unauthorized) })
                let count = try await User.query(on: app.db).filter(\.$email == "jit@example.com").count()
                XCTAssertEqual(count, 0)
            }
            config.verifiedDomain = nil; try await config.update(on: app.db)
            try await SSOIdentity(organizationID: org.requireID(), issuer: config.issuer, subject: "subject", userID: owner.requireID()).create(on: app.db)
            self.stub(app, claims: ["email": owner.email])
            let (_, state) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in
                req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
            }, afterResponse: { res async throws in XCTAssertEqual(res.status, .seeOther) })
            let tokens = try XCTUnwrap(app.tokenHasher), token = tokens.generate()
            let store = FluentAccountActionStore(database: app.db)
            try await store.issue(userID: owner.requireID(), purpose: .passwordReset, tokenHash: token.hash, targetEmail: owner.email)
            _ = try await store.resetPassword(tokenHash: token.hash, password: "recovered-password-fixture", passwordHasher: BcryptPasswordHasher(cost: 4))
            let count = try await SSOIdentity.query(on: app.db).filter(\.$user.$id == owner.requireID()).count()
            XCTAssertEqual(count, 0)
        }
    }
    func testInvitationStartKeepsTheReturnEncryptedAndOutOfTheIdPURL() async throws {
        try await withDB { app, _, _ in
            self.stub(app)
            let tokens = try XCTUnwrap(app.tokenHasher)
            struct Body: Content { let returnTo: String }
            struct Authorization: Content { let authorizationURL: String }
            let target = "/ko/invite#token=dummy-invitation"
            try await app.test(.POST, "api/sso/sso-test/start", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: "console.fixture.invalid")
                try req.content.encode(Body(returnTo: target))
                req.addCSRF(hasher: tokens, production: false)
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                guard res.status == .ok else { return }
                XCTAssertNil(res.headers.first(name: .location))
                let result = try res.content.decode(Authorization.self)
                XCTAssertTrue(result.authorizationURL.hasPrefix("https://idp.example.com/authorize?"))
                XCTAssertFalse(result.authorizationURL.contains("dummy-invitation"))
                let stored = try await SSOAttempt.query(on: app.db).first()
                let attempt = try XCTUnwrap(stored)
                XCTAssertNil(attempt.verifier.range(of: Data("dummy-invitation".utf8)))
                let clear = try tokens.openSSO(attempt.verifier, organizationID: attempt.$organization.id)
                let context = try XCTUnwrap(JSONSerialization.jsonObject(with: clear) as? [String: Any])
                XCTAssertEqual(context["returnTo"] as? String, target)
                XCTAssertEqual(context["origin"] as? String, "https://console.fixture.invalid")
                XCTAssertEqual(context["protocolName"] as? String, "oidc")
                let verifier = try XCTUnwrap(context["verifier"] as? String)
                let query = try XCTUnwrap(URLComponents(string: result.authorizationURL)?.queryItems)
                XCTAssertEqual(query.first { $0.name == "code_challenge" }?.value, OIDCIdentity.challenge(verifier))
                XCTAssertTrue(res.headers[.setCookie].contains { $0.hasPrefix("swr_sso=") && $0.lowercased().contains("httponly") })
            })
        }
    }

    func testEncryptedInvitationReturnSurvivesCallbackAndRemainsSingleUse() async throws {
        try await withDB { app, org, _ in
            self.stub(app)
            let (attempt, state) = try await self.attempt(app, org: org)
            let tokens = try XCTUnwrap(app.tokenHasher), target = "/ja/invite#token=dummy-invitation"
            attempt.verifier = try SSOLoginContext.seal(verifier: String(repeating: "v", count: 43),
                protocolName: "oidc", origin: "https://console.fixture.invalid", returnTo: target,
                locale: nil, tokens: tokens, organizationID: org.requireID())
            try await attempt.update(on: app.db)
            let path = "api/sso/callback?state=\(state)&code=fixture"
            try await app.test(.GET, path, beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: "console.fixture.invalid")
                req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .seeOther)
                XCTAssertEqual(res.headers.first(name: .location), target)
                XCTAssertTrue(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
                XCTAssertEqual(res.headers.first(name: "Referrer-Policy"), "no-referrer")
            })
            let attempts = try await SSOAttempt.query(on: app.db).count()
            let sessions = try await Session.query(on: app.db).count()
            let verifications = try await AccountEmailVerification.query(on: app.db).count()
            let memberships = try await Membership.query(on: app.db).count()
            XCTAssertEqual(attempts, 0); XCTAssertEqual(sessions, 1)
            XCTAssertEqual(verifications, 0); XCTAssertEqual(memberships, 2)
            try await app.test(.GET, path, beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: "console.fixture.invalid")
                req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertNil(res.headers.first(name: .location))
                XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
        }
    }

    func testNewSSOContextRejectsAnotherHostButPreservesAnOldHostCallback() async throws {
        try await withDB { app, org, _ in
            self.stub(app)
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!,
                legacy: URL(string: "https://app.fixture.invalid")!, legacyUntil: Date().addingTimeInterval(300))
            let tokens = try XCTUnwrap(app.tokenHasher)
            for (host, status) in [("console.fixture.invalid", HTTPStatus.unauthorized), ("app.fixture.invalid", .seeOther)] {
                let (attempt, state) = try await self.attempt(app, org: org)
                attempt.verifier = try SSOLoginContext.seal(verifier: String(repeating: "v", count: 43),
                    protocolName: "oidc", origin: "https://app.fixture.invalid", returnTo: nil,
                    locale: "en", tokens: tokens, organizationID: org.requireID())
                try await attempt.update(on: app.db)
                try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: host)
                    req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, status)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                    if status == .seeOther { XCTAssertEqual(res.headers.first(name: .location), "/en/dashboard") }
                    else {
                        XCTAssertNil(res.headers.first(name: .location))
                        XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
                    }
                })
                let sessions = try await Session.query(on: app.db).count()
                XCTAssertEqual(sessions, status == .seeOther ? 1 : 0)
                // The rejected host leaves no audit row. The accepted callback proves that the query sees audit rows.
                let audits = try await AuditEvent.query(on: app.db).all().map(\.action).sorted()
                XCTAssertEqual(audits, status == .seeOther ? ["auth.login.succeeded", "sso.jit.created", "sso.login.succeeded"] : [])
            }
        }
    }

    func testInvitationStartRequiresCSRFAndRejectsUnsafeDestinationsBeforeCreatingState() async throws {
        try await withDB { app, _, _ in
            self.stub(app)
            let tokens = try XCTUnwrap(app.tokenHasher)
            struct Body: Content { let returnTo: String }
            try await app.test(.POST, "api/sso/sso-test/start", beforeRequest: { req in
                try req.content.encode(Body(returnTo: "/ko/invite#token=dummy"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            for target in ["https://attacker.invalid", "//attacker.invalid", "/ko/dashboard#token=dummy",
                           "/xx/invite#token=dummy", "/ko/invite#token=dummy&session=other"] {
                try await app.test(.POST, "api/sso/sso-test/start", beforeRequest: { req in
                    try req.content.encode(Body(returnTo: target))
                    req.addCSRF(hasher: tokens, production: false)
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .unprocessableEntity)
                    XCTAssertNil(res.headers.first(name: .location))
                    XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix("swr_sso=") })
                })
            }
            let attempts = try await SSOAttempt.query(on: app.db).count()
            let sessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(attempts, 0); XCTAssertEqual(sessions, 0)
        }
    }

    func testStartBindsStateNonceAndPKCE() async throws {
        try await withDB { app, _, _ in
            self.stub(app)
            for locale in [nil, "en", "ja"] as [String?] {
                let suffix = locale.map { "?locale=\($0)" } ?? ""
                try await app.test(.GET, "api/sso/sso-test/start" + suffix, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .seeOther)
                    let location = try XCTUnwrap(res.headers.first(name: .location))
                    let query = try XCTUnwrap(URLComponents(string: location)?.queryItems)
                    let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
                    XCTAssertEqual(values["response_type"], "code"); XCTAssertEqual(values["code_challenge_method"], "S256")
                    let tokens = try XCTUnwrap(app.tokenHasher)
                    let hash = tokens.hash(try XCTUnwrap(values["state"]))
                    let stored = try await SSOAttempt.query(on: app.db).filter(\.$stateHash == hash).first()
                    let row = try XCTUnwrap(stored)
                    XCTAssertEqual(values["nonce"], row.nonce)
                    let context = try JSONDecoder().decode(SSOLoginContext.self, from: tokens.openSSO(row.verifier, organizationID: row.$organization.id))
                    XCTAssertEqual(context.version, 1)
                    XCTAssertEqual(context.origin, "https://console.fixture.invalid")
                    XCTAssertEqual(context.locale, locale)
                    XCTAssertEqual(values["code_challenge"], OIDCIdentity.challenge(context.verifier))
                    XCTAssertTrue(res.headers[.setCookie].contains { $0.hasPrefix("swr_sso=") && $0.lowercased().contains("httponly") })
                })
            }
        }
    }
    func testExistingNonMemberAndExpiredAttemptDenied() async throws {
        try await withDB { app, org, _ in
            let outsider = User(email: "outside@example.com", name: "Outside")
            try await outsider.create(on: app.db)
            self.stub(app, claims: ["email": outsider.email])
            let (_, first) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(first)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in XCTAssertEqual(res.status, .unauthorized) })
            self.stub(app)
            let (row, state) = try await self.attempt(app, org: org)
            row.expiresAt = Date(timeIntervalSince1970: 0); try await row.update(on: app.db)
            try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
            let audits = try await AuditEvent.query(on: app.db).all().map(\.action)
            XCTAssertEqual(audits, ["sso.login.denied_existing_account"], "Only the existing-account denial is audited")
            let count = try await Membership.query(on: app.db).filter(\.$user.$id == outsider.requireID()).count()
            XCTAssertEqual(count, 0)
        }
    }
    func testExistingMemberEmailIsNeverLinked() async throws {
        try await withDB { app, org, owner in
            self.stub(app, claims: ["email": owner.email])
            let (_, state) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in
                req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
            let sessions = try await Session.query(on: app.db).count()
            let identities = try await SSOIdentity.query(on: app.db).count()
            let denials = try await AuditEvent.query(on: app.db).filter(\.$action == "sso.login.denied_existing_account").filter(\.$outcomeRaw == "denied").count()
            XCTAssertEqual(sessions, 0); XCTAssertEqual(identities, 0); XCTAssertEqual(denials, 1)
        }
    }
    func testJITSessionAndStateReplay() async throws {
        try await withDB { app, org, _ in
            self.stub(app)
            let (_, state) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .seeOther)
                XCTAssertTrue(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
                XCTAssertFalse(res.body.string.contains("client-secret-fixture"))
            })
            let created = try await User.query(on: app.db).filter(\.$email == "jit@example.com").first()
            let user = try XCTUnwrap(created)
            let membership = try await Membership.query(on: app.db).filter(\.$user.$id == user.requireID()).filter(\.$organization.$id == org.requireID()).first()
            XCTAssertEqual(membership?.role, .member)
            let audit = try await AuditEvent.query(on: app.db).filter(\.$action == "sso.jit.created").count()
            XCTAssertEqual(audit, 1)
            let identities = try await SSOIdentity.query(on: app.db).all()
            XCTAssertEqual(identities.count, 1)
            XCTAssertEqual(identities.first?.$user.id, try user.requireID())
            XCTAssertEqual(identities.first?.$organization.id, try org.requireID())
            XCTAssertEqual(identities.first?.issuer, "https://idp.example.com")
            XCTAssertEqual(identities.first?.subject, "subject")
            let verification = try await AccountEmailVerification.query(on: app.db).filter(\.$user.$id == user.requireID()).count()
            XCTAssertEqual(verification, 0, "IdP 주장만으로 이메일 인증을 만들지 않는다")
            self.stub(app, claims: ["email": "renamed@example.com"])
            let (_, second) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(second)&code=fixture", beforeRequest: { req async throws in
                req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .seeOther)
                XCTAssertTrue(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
            self.stub(app, claims: ["sub": "different-subject"])
            let (_, third) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(third)&code=fixture", beforeRequest: { req async throws in
                req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
            let sessions = try await Session.query(on: app.db).filter(\.$user.$id == user.requireID()).count()
            let finalIdentities = try await SSOIdentity.query(on: app.db).count()
            let creations = try await AuditEvent.query(on: app.db).filter(\.$action == "sso.jit.created").count()
            XCTAssertEqual(sessions, 2); XCTAssertEqual(finalIdentities, 1); XCTAssertEqual(creations, 1)
            try await Membership.query(on: app.db).filter(\.$user.$id == user.requireID()).filter(\.$organization.$id == org.requireID()).delete()
            self.stub(app)
            let (_, removed) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(removed)&code=fixture", beforeRequest: { req async throws in
                req.headers.cookie = ["swr_sso": .init(string: "browser-binding")]
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
            let remainingSessions = try await Session.query(on: app.db).count()
            XCTAssertEqual(remainingSessions, 2)
            let audits = try await AuditEvent.query(on: app.db).count()
            try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            })
            let auditsAfterReplay = try await AuditEvent.query(on: app.db).count()
            XCTAssertGreaterThan(audits, 0); XCTAssertEqual(auditsAfterReplay, audits)
        }
    }
    func testOtherOrganizationEnforcingSSOBlocksThisIdP() async throws {
        try await withDB { app, org, _ in
            self.stub(app)
            let (_, first) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(first)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in XCTAssertEqual(res.status, .seeOther) })
            let created = try await User.query(on: app.db).filter(\.$email == "jit@example.com").first()
            let user = try XCTUnwrap(created)
            let other = try Organization(name: "Other", slug: "other-sso"); try await other.create(on: app.db)
            try await Membership(userID: user.requireID(), organizationID: other.requireID(), role: .member).create(on: app.db)
            let enforced = OrganizationSSO()
            enforced.$organization.id = try other.requireID(); enforced.protocolName = "oidc"; enforced.enabled = true; enforced.enforced = true
            enforced.issuer = "https://other-idp.example.com"; enforced.discoveryURL = "https://other-idp.example.com/discovery"; enforced.clientID = "other"
            enforced.allowedDomains = ["example.com"]; enforced.revision = UUID()
            try await enforced.create(on: app.db)
            self.stub(app)
            let (_, second) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(second)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .unauthorized)
                XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
        }
    }
    func testOIDCIssuerUTF8ByteLimit() async throws {
        try await withDB { app, org, owner in
            let tokens = try XCTUnwrap(app.tokenHasher), token = tokens.generate()
            try await Session(userID: owner.requireID(), tokenHash: token.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            struct Put: Content {
                let `protocol`: String; let enabled: Bool; let enforced: Bool; let issuer: String
                let client_id: String; let discovery_url: String; let allowed_domains: [String]
            }
            let prefix = "https://idp.example.com/한"
            let limit = prefix + String(repeating: "a", count: 2048 - prefix.utf8.count)
            let cases: [(String, HTTPResponseStatus)] = [(limit, .ok), (limit + "a", .unprocessableEntity)]
            for (issuer, expected) in cases {
                try await app.test(.PUT, "api/orgs/\(try org.requireID())/sso", beforeRequest: { req async throws in
                    try req.content.encode(Put(protocol: "oidc", enabled: true, enforced: false, issuer: issuer,
                                               client_id: "registry", discovery_url: "https://new-idp.example.com/discovery", allowed_domains: ["example.com"]))
                    req.headers.cookie = [SessionCookie.name: .init(string: token.plaintext)]
                    req.addCSRF(hasher: tokens, production: false)
                }, afterResponse: { res async throws in XCTAssertEqual(res.status, expected) })
                let saved = try await OrganizationSSO.query(on: app.db).first()
                XCTAssertEqual(saved?.issuer, limit)
            }
        }
    }

    func testChangingTrustConfigurationDropsIdentityLinks() async throws {
        try await withDB { app, org, owner in
            self.stub(app)
            let (_, state) = try await self.attempt(app, org: org)
            try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in XCTAssertEqual(res.status, .seeOther) })
            let before = try await SSOIdentity.query(on: app.db).count()
            XCTAssertEqual(before, 1)
            let tokens = try XCTUnwrap(app.tokenHasher), token = tokens.generate()
            try await Session(userID: owner.requireID(), tokenHash: token.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            struct Put: Content {
                let `protocol`: String; let enabled: Bool; let enforced: Bool; let issuer: String
                let client_id: String; let discovery_url: String; let allowed_domains: [String]
            }
            try await app.test(.PUT, "api/orgs/\(try org.requireID())/sso", beforeRequest: { req async throws in
                try req.content.encode(Put(protocol: "oidc", enabled: true, enforced: false, issuer: "https://new-idp.example.com",
                                           client_id: "registry", discovery_url: "https://new-idp.example.com/discovery", allowed_domains: ["example.com"]))
                req.headers.cookie = [SessionCookie.name: .init(string: token.plaintext)]
                req.addCSRF(hasher: tokens, production: false)
            }, afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) })
            let after = try await SSOIdentity.query(on: app.db).count()
            XCTAssertEqual(after, 0, "IdP 신뢰 설정이 바뀌면 이전 연결을 지운다")
        }
    }
    func testInvalidIdentityAndStateAreDenied() async throws {
        try await withDB { app, org, _ in
            let cases: [[String: String]] = [["aud": "other"], ["expired": "true"], ["nonce": "wrong"], ["verified": "false"], ["verified": "missing"], ["verified": "string"], ["sub": "missing"], ["sub": ""], ["sub": String(repeating: "s", count: 256)], ["email": "user@evil.example.com"]]
            for claims in cases {
                self.stub(app, claims: claims)
                let (_, state) = try await self.attempt(app, org: org)
                try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .unauthorized)
                    let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                    XCTAssertEqual(problem.status, 401)
                    XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
                })
            }
            for mode in ["forged", "pkce"] {
                self.stub(app, forged: mode == "forged")
                let (attempt, state) = try await self.attempt(app, org: org)
                if mode == "pkce" {
                    attempt.verifier = try app.tokenHasher!.sealSSO(Data(), organizationID: org.requireID())
                    try await attempt.update(on: app.db)
                }
                try await app.test(.GET, "api/sso/callback?state=\(state)&code=fixture", beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "browser-binding")] }, afterResponse: { res async throws in XCTAssertEqual(res.status, .unauthorized) })
            }
            self.stub(app)
            let (_, state) = try await self.attempt(app, org: org)
            for path in ["api/sso/callback?state=wrong&code=fixture", "api/sso/callback?state=\(state)&code=fixture"] {
                try await app.test(.GET, path, beforeRequest: { req async throws in req.headers.cookie = ["swr_sso": .init(string: "wrong-browser")] }, afterResponse: { res async throws in XCTAssertEqual(res.status, .unauthorized) })
            }
        }
    }
    func testOwnerSettingsSecretRedactionAndPlanLimit() async throws {
        try await withDB { app, org, owner in
            let tokens = try XCTUnwrap(app.tokenHasher), token = tokens.generate()
            try await Session(userID: owner.requireID(), tokenHash: token.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            let path = "api/orgs/\(try org.requireID())/sso"
            try await app.test(.GET, path, beforeRequest: { req async throws in req.headers.cookie = [SessionCookie.name: .init(string: token.plaintext)] }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                XCTAssertNil(json["client_secret"]); XCTAssertEqual(json["has_client_secret"] as? Bool, true)
            })
            let savedSub = try await OrganizationSubscription.query(on: app.db).first()
            let sub = try XCTUnwrap(savedSub); sub.tier = .pro; try await sub.update(on: app.db)
            try await app.test(.GET, path, beforeRequest: { req async throws in req.headers.cookie = [SessionCookie.name: .init(string: token.plaintext)] }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .forbidden)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem.detail, "요금제 한도")
            })
        }
    }
    func testEnforcedMemberDeniedAndOwnerRequiresTOTP() async throws {
        try await withDB { app, org, owner in
            let savedConfig = try await OrganizationSSO.query(on: app.db).first()
            let config = try XCTUnwrap(savedConfig); config.enforced = true; try await config.update(on: app.db)
            let tokens = try XCTUnwrap(app.tokenHasher), security = AccountSecurityStore(database: app.db, tokens: tokens)
            let member = User(email: "member@example.com", name: "Member", passwordHash: owner.passwordHash)
            try await member.create(on: app.db)
            try await Membership(userID: member.requireID(), organizationID: org.requireID(), role: .member).create(on: app.db)
            for user in [member, owner] {
                do {
                    _ = try await security.passwordLogin(userID: user.requireID(), expectedHash: user.passwordHash!, session: .init(userID: user.requireID(), tokenHash: tokens.generate().hash, expiresAt: Date().addingTimeInterval(3600)))
                    XCTFail("Enforced member and owner without TOTP must be denied")
                } catch { XCTAssertEqual((error as? any AbortError)?.status, .forbidden) }
            }
            struct Login: Content { let email: String; let password: String }
            try await app.test(.POST, "api/auth/login", beforeRequest: { req async throws in
                try req.content.encode(Login(email: member.email, password: "fixture-password"))
                req.addCSRF(hasher: tokens, production: false)
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .forbidden)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem.status, 403)
                XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
            let secret = TOTP.newSecret(), totp = UserTOTP(), now = Date()
            totp.$user.id = try owner.requireID(); totp.encryptedSecret = try tokens.sealTOTP(secret, userID: owner.requireID()); totp.confirmedAt = now
            try await totp.create(on: app.db)
            do {
                try await security.disable(userID: owner.requireID(), password: "fixture-password",
                    code: TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30)), passwords: BcryptPasswordHasher(cost: 4))
                XCTFail("Enforced owner emergency factor must be retained")
            } catch { XCTAssertEqual((error as? any AbortError)?.status, .forbidden) }
            let retainedFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == owner.requireID()).first()
            XCTAssertNotNil(retainedFactor)
            XCTAssertNil(retainedFactor?.lastUsedStep)
            let generated = tokens.generate()
            let result = try await security.passwordLogin(userID: owner.requireID(), expectedHash: owner.passwordHash!, session: .init(userID: owner.requireID(), tokenHash: generated.hash, expiresAt: now.addingTimeInterval(3600)))
            guard case let .pending(pending) = result else { return XCTFail("Owner must complete TOTP") }
            let actor = try await security.finishPending(token: pending, code: TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30)), recoveryCode: nil, sessionHash: generated.hash, now: now)
            XCTAssertNotNil(actor)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "sso.owner.emergency").count(); XCTAssertEqual(audits, 1)
            let nextTime = now.addingTimeInterval(30), userID = try owner.requireID()
            let proofStore = AccountActionProofStore(database: app.db, tokens: tokens,
                policy: AccountCredentialPolicy(relyingPartyID: nil, socialRevisions: [:]))
            let binding = AccountActionBinding(intentID: UUID(), action: .removePassword, sessionHash: generated.hash,
                bindingHash: tokens.generate().hash, origin: "https://console.fixture.invalid", locale: "ko")
            let issued = try await proofStore.passwordProof(userID: userID, binding: binding, currentPassword: "fixture-password",
                code: TOTP.code(secret: secret, step: Int64(nextTime.timeIntervalSince1970 / 30)), recoveryCode: nil,
                passwords: BcryptPasswordHasher(cost: 4), clock: { nextTime })
            let proof = try XCTUnwrap(issued)
            do {
                _ = try await proofStore.withProof(token: proof, userID: userID, binding: binding,
                    newSessionHash: tokens.generate().hash, clock: { nextTime }) { user, tx in
                    user.passwordHash = nil; try await user.update(on: tx); return true
                }
                XCTFail("Enforced owner password must be retained")
            } catch { XCTAssertEqual(error as? AccountActionProofStore.Failure, .policyDenied) }
            let retainedOwner = try await User.find(userID, on: app.db)
            XCTAssertNotNil(retainedOwner?.passwordHash)
        }
    }
}
