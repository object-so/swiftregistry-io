import XCTVapor
import Fluent
import FluentPostgresDriver
import RegistryCore
import Crypto
@testable import RegistryAPI

final class AccountCredentialHTTPDBTests: XCTestCase {
    private let host = "console.fixture.invalid", origin = "https://console.fixture.invalid"
    private enum RegistrationAuditFailure: Error { case injected }
    private struct RejectRegistrationAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on database: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: database)
            if model.action == AccountCredentialAction.registerPasskey.auditAction { throw RegistrationAuditFailure.injected }
        }
    }
    private func withDB(rejectRegistrationAudit: Bool = false, _ body: (Application, TokenHasher, User, String) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable credential HTTP PostgreSQL tests are not enabled.") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: origin)!)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "credential-http-fixture"), session = tokens.generate()
            app.tokenHasher = tokens; app.passwordHasher = BcryptPasswordHasher(cost: 4); configureSessionStore(app)
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: AuthController())
            let user = User(email: "credential-http@example.com", name: "Fixture",
                passwordHash: try await BcryptPasswordHasher(cost: 4).hash("current-http-password"))
            try await user.create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            if rejectRegistrationAudit { app.databases.middleware.use(RejectRegistrationAudit(), on: .psql) }
            try await body(app, tokens, user, session.plaintext)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }
    private func cookie(_ name: String, _ headers: HTTPHeaders) -> String? {
        let prefix = name + "="
        return headers[.setCookie].first { $0.hasPrefix(prefix) }?.split(separator: ";", maxSplits: 1).first.map { String($0.dropFirst(prefix.count)) }
    }
    private func issue(_ app: Application, _ tokens: TokenHasher, _ session: String, userID: UUID,
                       intent: AccountCredentialController.Intent) async throws -> (String, String) {
        var proof: String?, binding: String?
        try await app.test(.POST, "api/account/reauth/password", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.cookie = [SessionCookie.name: .init(string: session)]
            req.addCSRF(hasher: tokens)
            req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: userID.uuidString)
            try req.content.encode(AccountCredentialController.PasswordProof(intent: intent, currentPassword: "current-http-password", code: nil, recoveryCode: nil))
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            let ready = try res.content.decode(AccountCredentialController.Ready.self)
            XCTAssertEqual(ready.intentID, intent.id); XCTAssertGreaterThan(ready.expiresAt, Date())
            proof = self.cookie(AccountCredentialController.Cookie.proofName(production: false), res.headers)
            binding = self.cookie(AccountCredentialController.Cookie.bindingName(production: false), res.headers)
            XCTAssertNotNil(proof); XCTAssertNotNil(binding)
            for value in [proof, binding].compactMap({ $0 }) { XCTAssertFalse(res.body.string.contains(value)) }
            XCTAssertFalse(res.body.string.contains("current-http-password"))
            XCTAssertTrue(res.headers[.setCookie].allSatisfy { $0.contains("HttpOnly") && !$0.contains("Domain=") })
            XCTAssertTrue(res.headers.first(name: .cacheControl)?.contains("no-store") == true)
        })
        return (try XCTUnwrap(proof), try XCTUnwrap(binding))
    }

    func testStaleDisplayedAccountCannotRenameTheCurrentSessionAccount() async throws {
        try await withDB { app, tokens, displayedUser, oldSession in
            let other = User(email: "other-account-context@example.com", name: "Other fixture",
                             passwordHash: try await BcryptPasswordHasher(cost: 4).hash("current-http-password"))
            try await other.create(on: app.db)
            let current = tokens.generate()
            try await Session(userID: other.requireID(), tokenHash: current.hash,
                              expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            try await Session.query(on: app.db).filter(\.$tokenHash == tokens.hash(oldSession)).delete()
            let displayedID = try displayedUser.requireID(), currentID = try other.requireID()
            try await app.test(.PATCH, "api/account", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host)
                req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.replaceOrAdd(name: "X-Account-User-ID", value: displayedID.uuidString)
                req.headers.cookie = [SessionCookie.name: .init(string: current.plaintext)]
                req.addCSRF(hasher: tokens)
                try req.content.encode(AccountController.Profile(name: "Draft intended for the old account"))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .unauthorized)
            })
            let displayedAfter = try await User.find(displayedID, on: app.db)
            let currentAfter = try await User.find(currentID, on: app.db)
            XCTAssertEqual(displayedAfter?.name, "Fixture")
            XCTAssertEqual(currentAfter?.name, "Other fixture")
        }
    }

    func testAccountContextRequiresOneCanonicalMatchingIDAndAllowsMatchingOrUnboundReads() async throws {
        try await withDB { app, tokens, user, session in
            let id = try user.requireID()
            let invalid: [[String]] = [[], ["not-an-id"], [UUID().uuidString], [" " + id.uuidString],
                                      [id.uuidString + "," + id.uuidString], [id.uuidString, id.uuidString]]
            for values in invalid {
                try await app.test(.PATCH, "api/account", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: session)]
                    req.addCSRF(hasher: tokens)
                    for value in values { req.headers.add(name: AccountContextGuard.headerName, value: value) }
                    try req.content.encode(AccountController.Profile(name: "Must not be saved"))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unauthorized)
                    XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
                })
                let unchanged = try await User.find(id, on: app.db)
                XCTAssertEqual(unchanged?.name, "Fixture")
            }
            for value in [id.uuidString, id.uuidString.lowercased()] {
                try await app.test(.PATCH, "api/account", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: session)]
                    req.addCSRF(hasher: tokens)
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: value)
                    try req.content.encode(AccountController.Profile(name: "Correct subject"))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .noContent) })
            }
            let changed = try await User.find(id, on: app.db)
            XCTAssertEqual(changed?.name, "Correct subject")
            for value in [nil, id.uuidString.lowercased(), UUID().uuidString] as [String?] {
                try await app.test(.GET, "api/account", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.cookie = [SessionCookie.name: .init(string: session)]
                    if let value { req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: value) }
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, value == nil || value == id.uuidString.lowercased() ? .ok : .unauthorized)
                })
            }
        }
    }

    func testEveryAccountMutationRequiresTheDisplayedSubjectBeforeDecodingOrIssuingProof() async throws {
        try await withDB { app, tokens, _, session in
            let id = UUID().uuidString
            let paths: [(HTTPMethod, String)] = [
                (.PATCH, "api/account"), (.DELETE, "api/account"),
                (.POST, "api/account/totp/setup"), (.POST, "api/account/totp/confirm"), (.DELETE, "api/account/totp"),
                (.POST, "api/account/reauth/status"), (.POST, "api/account/reauth/password"),
                (.POST, "api/account/password"), (.DELETE, "api/account/password"),
                (.DELETE, "api/account/passkeys/" + id), (.DELETE, "api/account/connections/" + id),
                (.POST, "api/account/passkeys/options"), (.POST, "api/account/passkeys"),
                (.POST, "api/account/reauth/passkey/options"), (.POST, "api/account/reauth/passkey"),
                (.POST, "api/account/connections/github/start"), (.POST, "api/account/reauth/social/github"),
                (.POST, "api/account/reauth/mfa"), (.POST, "api/account/reauth/sso/" + id),
            ]
            for (method, path) in paths {
                try await app.test(method, path, beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: session)]
                    req.addCSRF(hasher: tokens)
                    try req.content.encode([String: String]())
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unauthorized, path)
                })
            }
            let challenges = try await AuthenticationChallenge.query(on: app.db).count()
            XCTAssertEqual(challenges, 0)
        }
    }

    func testCookieBoundUnlinkRotatesSessionAndCannotDeleteAnotherUsersIdentity() async throws {
        try await withDB { app, tokens, user, session in
            let other = User(email: "other-credential-http@example.com", name: "Other")
            try await other.create(on: app.db)
            let owned = SocialIdentity(provider: .github, subject: "123", userID: try user.requireID())
            let foreign = SocialIdentity(provider: .google, subject: "private-google-subject-fixture", userID: try other.requireID())
            try await owned.create(on: app.db); try await foreign.create(on: app.db)
            for identity in [foreign, owned] {
                let id = try identity.requireID(), own = identity.$user.id == user.id
                let intent = AccountCredentialController.Intent(id: UUID(), kind: .unlink, target: id.uuidString, locale: "ko")
                let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
                var rotated: String?
                try await app.test(.DELETE, "api/account/connections/\(id)", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                    req.addCSRF(hasher: tokens)
                    try req.content.encode(AccountCredentialController.Confirmation(intentID: intent.id))
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, own ? .noContent : .forbidden)
                    if own {
                        rotated = self.cookie(SessionCookie.name, res.headers)
                        XCTAssertNotNil(rotated); XCTAssertNotEqual(rotated, session)
                        XCTAssertEqual(self.cookie("swr_account_proof", res.headers), "")
                    } else {
                        XCTAssertTrue(res.headers[.setCookie].isEmpty)
                        XCTAssertFalse(res.body.string.contains(foreign.subject))
                    }
                })
                let saved = try await SocialIdentity.find(id, on: app.db)
                if own {
                    XCTAssertNil(saved)
                    let rows = try await Session.query(on: app.db).filter(\.$user.$id == user.requireID()).all()
                    XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows.first?.tokenHash, tokens.hash(try XCTUnwrap(rotated)))
                } else { XCTAssertNotNil(saved) }
            }
        }
    }

    func testLastMethodDenialIsDistinctAndMissingCSRFCannotIssueProof() async throws {
        try await withDB { app, tokens, user, session in
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .removePassword, target: nil, locale: "en")
            try await app.test(.POST, "api/account/reauth/password", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host)
                req.headers.cookie = [SessionCookie.name: .init(string: session)]
                req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                try req.content.encode(AccountCredentialController.PasswordProof(intent: intent, currentPassword: "current-http-password", code: nil, recoveryCode: nil))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .forbidden); XCTAssertTrue(res.headers[.setCookie].isEmpty)
            })
            let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
            try await app.test(.DELETE, "api/account/password", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host)
                req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
                req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                req.addCSRF(hasher: tokens)
                try req.content.encode(AccountCredentialController.Confirmation(intentID: intent.id))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .conflict)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem.type, "https://swiftregistry.io/problems/last-sign-in-method")
                XCTAssertTrue(res.headers[.setCookie].isEmpty)
            })
        }
    }

    func testPasswordChangeRequiresTheExactFreshIntentAndRotatesSession() async throws {
        try await withDB { app, tokens, user, session in
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .setPassword, target: nil, locale: "ko")
            let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
            for index in 0..<3 {
                let request = AccountCredentialController.PasswordChange(intentID: index == 0 ? UUID() : intent.id,
                    new: index == 1 ? "password1234" : "new-http-password-fixture")
                try await app.test(.POST, "api/account/password", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                    req.addCSRF(hasher: tokens); try req.content.encode(request)
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, index == 0 ? .forbidden : (index == 1 ? .unprocessableEntity : .noContent))
                    if index < 2 { XCTAssertTrue(res.headers[.setCookie].isEmpty) }
                    else { XCTAssertNotNil(self.cookie(SessionCookie.name, res.headers)); XCTAssertEqual(self.cookie("swr_account_proof", res.headers), "") }
                })
            }
            let saved = try await User.find(user.requireID(), on: app.db)
            let verified = try await BcryptPasswordHasher(cost: 4).verify("new-http-password-fixture", against: XCTUnwrap(saved?.passwordHash))
            XCTAssertTrue(verified)
            let original = try await Session.query(on: app.db).filter(\.$tokenHash == tokens.hash(session)).count()
            XCTAssertEqual(original, 0)
        }
    }

    func testPasskeyRemovalCannotDeleteAnotherUsersKey() async throws {
        try await withDB { app, tokens, user, session in
            let other = User(email: "foreign-passkey@example.test", name: "Other")
            try await other.create(on: app.db)
            var keys: [UserPasskey] = []
            for (owner, value) in [(other, "foreign"), (user, "owned")] {
                let key = UserPasskey()
                key.$user.id = try owner.requireID(); key.credentialID = PasskeyController.base64(Data(value.utf8))
                key.publicKey = Data([1]); key.relyingPartyID = self.host; key.signCount = 0; key.createdAt = Date(); key.name = value
                try await key.create(on: app.db); keys.append(key)
            }
            for key in keys {
                let id = try key.requireID(), owned = key.$user.id == user.id
                let intent = AccountCredentialController.Intent(id: UUID(), kind: .removePasskey, target: id.uuidString, locale: "ko")
                let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
                try await app.test(.DELETE, "api/account/passkeys/\(id)", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
                    req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                    req.addCSRF(hasher: tokens); try req.content.encode(AccountCredentialController.Confirmation(intentID: intent.id))
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, owned ? .noContent : .forbidden)
                    if !owned { XCTAssertTrue(res.headers[.setCookie].isEmpty) }
                })
                let saved = try await UserPasskey.find(id, on: app.db)
                if owned { XCTAssertNil(saved) } else { XCTAssertNotNil(saved) }
            }
        }
    }

    private struct KeyRegistration: Content {
        let intentID: UUID
        let name: String
        let credential: PasskeyRealmFixture.Payload.Credential
    }

    private func registrationOptions(_ app: Application, tokens: TokenHasher, userID: UUID, session: String, proof: String, binding: String,
                                     intent: AccountCredentialController.Intent) async throws -> PasskeyController.RegistrationOptions {
        var options: PasskeyController.RegistrationOptions?
        try await app.test(.POST, "api/account/passkeys/options", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
            req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: userID.uuidString)
            req.addCSRF(hasher: tokens); try req.content.encode(intent)
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok); XCTAssertTrue(res.headers[.setCookie].isEmpty)
            options = try res.content.decode(PasskeyController.RegistrationOptions.self)
            XCTAssertEqual(options?.rp.id, self.host); XCTAssertEqual(options?.authenticatorSelection.userVerification, "required")
        })
        return try XCTUnwrap(options)
    }

    private func registerKey(_ app: Application, tokens: TokenHasher, userID: UUID, session: String, proof: String, binding: String,
                             body: KeyRegistration, expected: HTTPStatus) async throws -> HTTPHeaders {
        var headers = HTTPHeaders()
        try await app.test(.POST, "api/account/passkeys", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
            req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: userID.uuidString)
            req.addCSRF(hasher: tokens); try req.content.encode(body)
        }, afterResponse: { res async in
            XCTAssertEqual(res.status, expected); headers = res.headers
            if expected != .created { XCTAssertTrue(res.headers[.setCookie].isEmpty) }
        })
        return headers
    }

    func testVerifiedRegistrationRotatesSessionAndProducesALoginUsableKey() async throws {
        try await withDB { app, tokens, user, session in
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .registerPasskey, target: nil, locale: "ko")
            let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
            let options = try await self.registrationOptions(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding, intent: intent)
            let key = P256.Signing.PrivateKey(), id = Data("new-bound-credential".utf8)
            let payload = try PasskeyRealmFixture.registration(key: key, credentialID: id, challenge: options.challenge, origin: URL(string: self.origin)!)
            let body = KeyRegistration(intentID: intent.id, name: "Bound credential", credential: payload.credential)
            let headers = try await self.registerKey(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding, body: body, expected: .created)
            XCTAssertNotNil(self.cookie(SessionCookie.name, headers)); XCTAssertEqual(self.cookie("swr_account_proof", headers), "")
            _ = try await self.registerKey(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding, body: body, expected: .unauthorized)
            let saved = try await UserPasskey.query(on: app.db).filter(\.$user.$id == user.requireID()).all()
            XCTAssertEqual(saved.count, 1); XCTAssertEqual(saved.first?.relyingPartyID, self.host)
            var challenge: String?, loginBinding: String?
            try await app.test(.POST, "api/auth/passkey/options", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.addCSRF(hasher: tokens); try req.content.encode([String: String]())
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                challenge = try res.content.decode(PasskeyController.AuthenticationOptions.self).challenge
                loginBinding = self.cookie("swr_passkey", res.headers)
            })
            let assertion = try PasskeyRealmFixture.assertion(key: key, credentialID: id, challenge: XCTUnwrap(challenge), origin: URL(string: self.origin)!, counter: 1)
            let browser = try XCTUnwrap(loginBinding)
            try await app.test(.POST, "api/auth/passkey", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.cookie = ["swr_passkey": .init(string: browser)]; req.addCSRF(hasher: tokens)
                try req.content.encode(assertion)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .ok); XCTAssertNotNil(self.cookie(SessionCookie.name, res.headers))
            })
        }
    }

    func testRegistrationDoesNotAcceptAPasswordOnlyFallbackAndRejectsWrongBrowserIntentOriginOrUV() async throws {
        try await withDB { app, tokens, user, session in
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .registerPasskey, target: nil, locale: "ko")
            try await app.test(.POST, "api/account/passkeys/options", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host); req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.cookie = [SessionCookie.name: .init(string: session)]; req.addCSRF(hasher: tokens)
                req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                try req.content.encode(["id": intent.id.uuidString, "kind": "registerPasskey", "locale": "ko", "currentPassword": "current-http-password"])
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
            for wrongOrigin in [true, false] {
                let options = try await self.registrationOptions(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding, intent: intent)
                let key = P256.Signing.PrivateKey(), id = Data("invalid-registration".utf8)
                let payload = try PasskeyRealmFixture.registration(key: key, credentialID: id, challenge: options.challenge,
                    origin: URL(string: wrongOrigin ? "https://app.fixture.invalid" : self.origin)!)
                let credential: PasskeyRealmFixture.Payload.Credential
                if wrongOrigin { credential = payload.credential }
                else {
                    var attestation = try PasskeyController.decode(XCTUnwrap(payload.credential.response.attestationObject))
                    let range = try XCTUnwrap(attestation.range(of: Data(SHA256.hash(data: Data(self.host.utf8)))))
                    attestation[range.lowerBound + 32] = 0x41
                    credential = .init(id: payload.credential.id, rawId: payload.credential.rawId,
                        response: .init(clientDataJSON: payload.credential.response.clientDataJSON, attestationObject: PasskeyController.base64(attestation)))
                }
                _ = try await self.registerKey(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding,
                    body: KeyRegistration(intentID: UUID(), name: "Invalid", credential: credential), expected: .forbidden)
                _ = try await self.registerKey(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: "other-browser",
                    body: KeyRegistration(intentID: intent.id, name: "Invalid", credential: credential), expected: .forbidden)
                _ = try await self.registerKey(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding,
                    body: KeyRegistration(intentID: intent.id, name: "Invalid", credential: credential), expected: .forbidden)
                let pending = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(options.challenge)).count()
                XCTAssertEqual(pending, 0)
            }
            let keys = try await UserPasskey.query(on: app.db).filter(\.$user.$id == user.requireID()).count(); XCTAssertEqual(keys, 0)
        }
    }

    func testRevokedAccountProofCannotCompleteAnOutstandingRegistration() async throws {
        try await withDB { app, tokens, user, session in
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .registerPasskey, target: nil, locale: "ko")
            let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
            let options = try await self.registrationOptions(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding, intent: intent)
            try await AuthenticationChallenge.query(on: app.db).filter(\.$purpose == AccountChallengePurpose.proof.rawValue).delete()
            let payload = try PasskeyRealmFixture.registration(key: P256.Signing.PrivateKey(), credentialID: Data("revoked-registration".utf8),
                challenge: options.challenge, origin: URL(string: self.origin)!)
            _ = try await self.registerKey(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding,
                body: KeyRegistration(intentID: intent.id, name: "Revoked", credential: payload.credential), expected: .forbidden)
            let keys = try await UserPasskey.query(on: app.db).count(); XCTAssertEqual(keys, 0)
        }
    }

    func testRegistrationAuditFailurePreservesProofOldCredentialsAndSession() async throws {
        try await withDB(rejectRegistrationAudit: true) { app, tokens, user, session in
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .registerPasskey, target: nil, locale: "ko")
            let (proof, binding) = try await self.issue(app, tokens, session, userID: try user.requireID(), intent: intent)
            let options = try await self.registrationOptions(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding, intent: intent)
            let payload = try PasskeyRealmFixture.registration(key: P256.Signing.PrivateKey(), credentialID: Data("audit-registration".utf8),
                challenge: options.challenge, origin: URL(string: self.origin)!)
            _ = try await self.registerKey(app, tokens: tokens, userID: try user.requireID(), session: session, proof: proof, binding: binding,
                body: KeyRegistration(intentID: intent.id, name: "Audit failure", credential: payload.credential), expected: .internalServerError)
            let keys = try await UserPasskey.query(on: app.db).count(); XCTAssertEqual(keys, 0)
            let sessions = try await Session.query(on: app.db).all(); XCTAssertEqual(sessions.count, 1)
            XCTAssertEqual(sessions.first?.tokenHash, tokens.hash(session))
            let savedProof = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(proof)).first()
            XCTAssertNotNil(savedProof)
            let savedUser = try await User.find(user.requireID(), on: app.db); XCTAssertEqual(savedUser?.passwordHash, user.passwordHash)
        }
    }
}
