import XCTVapor
import Fluent
import FluentPostgresDriver
import RegistryCore
@testable import RegistryAPI

final class AccountCredentialHTTPDBTests: XCTestCase {
    private let host = "console.fixture.invalid", origin = "https://console.fixture.invalid"
    private func withDB(_ body: (Application, TokenHasher, User, String) async throws -> Void) async throws {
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
            try app.register(collection: AccountCredentialController())
            let user = User(email: "credential-http@example.com", name: "Fixture",
                passwordHash: try await BcryptPasswordHasher(cost: 4).hash("current-http-password"))
            try await user.create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            try await body(app, tokens, user, session.plaintext)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }
    private func cookie(_ name: String, _ headers: HTTPHeaders) -> String? {
        let prefix = name + "="
        return headers[.setCookie].first { $0.hasPrefix(prefix) }?.split(separator: ";", maxSplits: 1).first.map { String($0.dropFirst(prefix.count)) }
    }
    private func issue(_ app: Application, _ tokens: TokenHasher, _ session: String,
                       intent: AccountCredentialController.Intent) async throws -> (String, String) {
        var proof: String?, binding: String?
        try await app.test(.POST, "api/account/reauth/password", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: self.host)
            req.headers.replaceOrAdd(name: .origin, value: self.origin)
            req.headers.cookie = [SessionCookie.name: .init(string: session)]
            req.addCSRF(hasher: tokens)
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
                let (proof, binding) = try await self.issue(app, tokens, session, intent: intent)
                var rotated: String?
                try await app.test(.DELETE, "api/account/connections/\(id)", beforeRequest: { req in
                    req.headers.replaceOrAdd(name: .host, value: self.host)
                    req.headers.replaceOrAdd(name: .origin, value: self.origin)
                    req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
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
        try await withDB { app, tokens, _, session in
            let intent = AccountCredentialController.Intent(id: UUID(), kind: .removePassword, target: nil, locale: "en")
            try await app.test(.POST, "api/account/reauth/password", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host)
                req.headers.cookie = [SessionCookie.name: .init(string: session)]
                try req.content.encode(AccountCredentialController.PasswordProof(intent: intent, currentPassword: "current-http-password", code: nil, recoveryCode: nil))
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .forbidden); XCTAssertTrue(res.headers[.setCookie].isEmpty)
            })
            let (proof, binding) = try await self.issue(app, tokens, session, intent: intent)
            try await app.test(.DELETE, "api/account/password", beforeRequest: { req in
                req.headers.replaceOrAdd(name: .host, value: self.host)
                req.headers.replaceOrAdd(name: .origin, value: self.origin)
                req.headers.cookie = [SessionCookie.name: .init(string: session), "swr_account_proof": .init(string: proof), "swr_account_binding": .init(string: binding)]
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
}
