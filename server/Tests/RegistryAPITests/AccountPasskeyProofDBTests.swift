import XCTVapor
import Fluent
import FluentPostgresDriver
import Crypto
import RegistryCore
@testable import RegistryAPI

/// A software ES256 authenticator exercises real signature/UV checks, not physical-device availability.
final class AccountPasskeyProofDBTests: XCTestCase {
    private let origin = URL(string: "https://console.fixture.invalid")!
    private func withDB(_ body: (Application, TokenHasher, User, String) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable passkey proof PostgreSQL tests are not enabled.") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.dashboardOrigins = try DashboardOrigins(primary: origin)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations()); try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "passkey-proof-fixture"), session = tokens.generate()
            app.tokenHasher = tokens; app.passwordHasher = BcryptPasswordHasher(cost: 4)
            configureSessionStore(app); RegistryRouting.installProblemRenderer(app)
            try app.register(collection: AccountPasskeyProofController())
            app.grouped(AccountSecurityBoundary(), SessionGuard(), AccountContextGuard()).post("api", "account", "password", use: AccountCredentialController().setPassword)
            let user = User(email: "passkey-proof@example.com", name: "Passwordless")
            try await user.create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            try await body(app, tokens, user, session.plaintext)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }
    private func seed(_ app: Application, user: User, key: P256.Signing.PrivateKey, id: Data, rp: String) async throws -> UserPasskey {
        let raw = key.publicKey.x963Representation
        let cose = Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
            + raw.subdata(in: 1..<33) + Data([0x22, 0x58, 0x20]) + raw.subdata(in: 33..<65)
        let row = UserPasskey()
        row.$user.id = try user.requireID(); row.credentialID = PasskeyController.base64(id); row.relyingPartyID = rp
        row.publicKey = cose; row.signCount = 0; row.name = "Proof fixture"; row.createdAt = Date()
        try await row.create(on: app.db)
        return row
    }
    private func requestHeaders(_ req: inout XCTHTTPRequest, tokens: TokenHasher, userID: UUID, session: String, browser: String? = nil) {
        req.headers.replaceOrAdd(name: .host, value: origin.host!)
        req.headers.replaceOrAdd(name: .origin, value: origin.absoluteString)
        req.headers.cookie = [SessionCookie.name: .init(string: session)]
        if let browser { req.headers.cookie?["swr_account_binding"] = .init(string: browser) }
        req.addCSRF(hasher: tokens)
        req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: userID.uuidString)
    }
    private func start(_ app: Application, tokens: TokenHasher, userID: UUID, session: String,
                       intent: AccountCredentialController.Intent) async throws -> (AccountPasskeyProofController.Options, String) {
        var options: AccountPasskeyProofController.Options?, binding: String?
        try await app.test(.POST, "api/account/reauth/passkey/options", beforeRequest: { req in
            self.requestHeaders(&req, tokens: tokens, userID: userID, session: session)
            try req.content.encode(intent)
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            options = try res.content.decode(AccountPasskeyProofController.Options.self)
            binding = res.headers[.setCookie].first { $0.hasPrefix("swr_account_binding=") }?.split(separator: ";").first.map { String($0.dropFirst("swr_account_binding=".count)) }
        })
        return (try XCTUnwrap(options), try XCTUnwrap(binding))
    }
    private struct Assertion: Content {
        let intentID: UUID
        let credential: PasskeyRealmFixture.Payload.Credential
    }

    func testPasswordlessAccountCanProveCurrentPasskeyWithoutCreatingLoginSessionAndCannotReplay() async throws {
        try await withDB { app, tokens, user, session in
            let key = P256.Signing.PrivateKey(), id = Data("current-passkey-proof".utf8)
            let saved = try await self.seed(app, user: user, key: key, id: id, rp: self.origin.host!)
            _ = try await self.seed(app, user: user, key: P256.Signing.PrivateKey(), id: Data("legacy-passkey-proof".utf8), rp: "app.fixture.invalid")
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .setPassword, target: nil, locale: "ko")
            let (options, binding) = try await self.start(app, tokens: tokens, userID: try user.requireID(), session: session, intent: intent)
            XCTAssertEqual(options.allowCredentials.map(\.id), [saved.credentialID]); XCTAssertEqual(options.userVerification, "required")
            let credential = try PasskeyRealmFixture.assertion(key: key, credentialID: id, challenge: options.challenge, origin: self.origin, counter: 1).credential
            var proof: String?
            for replay in [false, true] {
                try await app.test(.POST, "api/account/reauth/passkey", beforeRequest: { req in
                    self.requestHeaders(&req, tokens: tokens, userID: try user.requireID(), session: session, browser: binding)
                    try req.content.encode(Assertion(intentID: intent.id, credential: credential))
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, replay ? .forbidden : .ok)
                    if !replay {
                        let ready = try res.content.decode(AccountCredentialController.Ready.self)
                        XCTAssertEqual(ready.intentID, intent.id)
                        XCTAssertTrue(res.headers[.setCookie].contains { $0.hasPrefix("swr_account_proof=") })
                        proof = res.headers[.setCookie].first { $0.hasPrefix("swr_account_proof=") }?.split(separator: ";").first.map { String($0.dropFirst("swr_account_proof=".count)) }
                        XCTAssertFalse(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
                    }
                })
            }
            let row = try await UserPasskey.find(saved.id, on: app.db)
            XCTAssertEqual(row?.signCount, 1)
            let count = try await Session.query(on: app.db).filter(\.$user.$id == user.requireID()).count()
            XCTAssertEqual(count, 1)
            let verifiedProof = try XCTUnwrap(proof)
            try await app.test(.POST, "api/account/password", beforeRequest: { req in
                self.requestHeaders(&req, tokens: tokens, userID: try user.requireID(), session: session, browser: binding)
                req.headers.cookie?["swr_account_proof"] = .init(string: verifiedProof)
                try req.content.encode(AccountCredentialController.PasswordChange(intentID: intent.id, new: "passkey-backed-password-fixture"))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
                XCTAssertTrue(res.headers[.setCookie].contains { $0.hasPrefix(SessionCookie.name + "=") })
            })
            let updated = try await User.find(user.requireID(), on: app.db)
            let matches = try await BcryptPasswordHasher(cost: 4).verify("passkey-backed-password-fixture", against: XCTUnwrap(updated?.passwordHash))
            XCTAssertTrue(matches)
        }
    }

    func testRemovedTargetCannotBeVerificationSourceAndWrongOriginConsumesAttempt() async throws {
        try await withDB { app, tokens, user, session in
            let key = P256.Signing.PrivateKey(), id = Data("target-passkey-proof".utf8)
            let saved = try await self.seed(app, user: user, key: key, id: id, rp: self.origin.host!)
            let remove = AccountCredentialController.Intent(id: UUID(), kind: .removePasskey, target: try saved.requireID().uuidString, locale: "ko")
            try await app.test(.POST, "api/account/reauth/passkey/options", beforeRequest: { req in
                self.requestHeaders(&req, tokens: tokens, userID: try user.requireID(), session: session); try req.content.encode(remove)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            for wrongOrigin in [true, false] {
                let intent = AccountCredentialController.Intent(id: UUID(), kind: .setPassword, target: nil, locale: "ko")
                let (options, binding) = try await self.start(app, tokens: tokens, userID: try user.requireID(), session: session, intent: intent)
                let base = try PasskeyRealmFixture.assertion(key: key, credentialID: id, challenge: options.challenge,
                    origin: wrongOrigin ? URL(string: "https://app.fixture.invalid")! : self.origin, counter: 1).credential
                let forged: PasskeyRealmFixture.Payload.Credential
                if wrongOrigin { forged = base }
                else {
                    // A valid signature without UV must still fail; do not let a bad signature mask that requirement.
                    let client = try PasskeyController.decode(base.response.clientDataJSON)
                    let authData = Data(SHA256.hash(data: Data(self.origin.host!.utf8))) + Data([0x01, 0, 0, 0, 1])
                    let signature = try key.signature(for: authData + Data(SHA256.hash(data: client))).derRepresentation
                    forged = .init(id: base.id, rawId: base.rawId, response: .init(clientDataJSON: base.response.clientDataJSON,
                        authenticatorData: PasskeyController.base64(authData), signature: PasskeyController.base64(signature)))
                }
                try await app.test(.POST, "api/account/reauth/passkey", beforeRequest: { req in
                    self.requestHeaders(&req, tokens: tokens, userID: try user.requireID(), session: session, browser: binding)
                    try req.content.encode(Assertion(intentID: intent.id, credential: forged))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
                let row = try await UserPasskey.find(saved.id, on: app.db)
                XCTAssertEqual(row?.signCount, 0)
                let remaining = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(options.challenge)).count()
                XCTAssertEqual(remaining, 0)
            }
        }
    }
}
