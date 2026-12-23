import XCTVapor
import Fluent
import FluentPostgresDriver
import RegistryCore
import SQLKit
@testable import RegistryAPI

class SSOAdmissionDBTestCase: XCTestCase {
    fileprivate struct Settings: Content {
        let `protocol` = "oidc"
        let enabled = true
        let enforced: Bool
        let issuer = "https://idp.example.test"
        let client_id: String
        let discovery_url = "https://idp.example.test/discovery"
        let allowed_domains = ["example.test"]
    }
    func withDB(_ body: (Application, Organization, User, TokenHasher, String) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable SSO admission PostgreSQL tests are not enabled.") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations()); try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "sso-admission-fixture"), session = tokens.generate()
            app.tokenHasher = tokens; app.passwordHasher = BcryptPasswordHasher(cost: 4)
            app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!)
            configureSessionStore(app); RegistryRouting.installProblemRenderer(app)
            try app.register(collection: SSOController())
            let org = try Organization(name: "Admission", slug: "admission-fixture")
            try await org.create(on: app.db)
            let owner = User(email: "owner@example.test", name: "Owner",
                passwordHash: try await BcryptPasswordHasher(cost: 4).hash("admission-password-fixture"))
            try await owner.create(on: app.db)
            try await Membership(userID: owner.requireID(), organizationID: org.requireID(), role: .owner).create(on: app.db)
            try await OrganizationSubscription(organizationID: org.requireID(), tier: .enterprise, customerKey: String(repeating: "x", count: 24),
                currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(3600)).create(on: app.db)
            let config = OrganizationSSO()
            config.$organization.id = try org.requireID(); config.protocolName = "oidc"; config.enabled = true; config.enforced = false
            config.issuer = "https://idp.example.test"; config.clientID = "registry"; config.discoveryURL = "https://idp.example.test/discovery"
            config.allowedDomains = ["example.test"]; config.revision = UUID()
            try await config.create(on: app.db)
            try await Session(userID: owner.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            try await body(app, org, owner, tokens, session.plaintext)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }

    func put(_ app: Application, org: Organization, tokens: TokenHasher, session: String,
                     expected: HTTPStatus, clientID: String = "registry") async throws {
        try await app.test(.PUT, "api/orgs/\(try org.requireID())/sso", beforeRequest: { req in
            req.headers.replaceOrAdd(name: .host, value: "console.fixture.invalid")
            req.headers.replaceOrAdd(name: .origin, value: "https://console.fixture.invalid")
            req.headers.cookie = [SessionCookie.name: .init(string: session)]; req.addCSRF(hasher: tokens)
            try req.content.encode(Settings(enforced: true, client_id: clientID))
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, expected)
            if expected == .conflict && res.status == .conflict {
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem.type, "https://swiftregistry.io/problems/sso-emergency-preparation-required")
            }
        })
    }
}

final class SSOEmergencyAdmissionDBTests: SSOAdmissionDBTestCase {
    private func prepare(_ user: User, app: Application, tokens: TokenHasher, password: Bool = true) async throws {
        if password { user.passwordHash = try await BcryptPasswordHasher(cost: 4).hash("admission-password-fixture") }
        else { user.passwordHash = nil }
        try await user.update(on: app.db)
        let factor = UserTOTP()
        factor.$user.id = try user.requireID(); factor.encryptedSecret = try tokens.sealTOTP(TOTP.newSecret(), userID: user.requireID())
        factor.confirmedAt = Date(); try await factor.create(on: app.db)
    }
    func testNewEnforcementRequiresBothFactorsAndKeepsConfigurationOnDenial() async throws {
        for factor in ["neither", "password", "totp"] {
            try await withDB { app, org, owner, tokens, session in
                if factor == "neither" { owner.passwordHash = nil; try await owner.update(on: app.db) }
                if factor == "totp" { try await self.prepare(owner, app: app, tokens: tokens, password: false) }
                let before = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
                let revision = try XCTUnwrap(before?.revision)
                try await self.put(app, org: org, tokens: tokens, session: session, expected: .conflict)
                let after = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
                XCTAssertEqual(after?.enforced, false); XCTAssertEqual(after?.revision, revision)
                let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "sso.configuration.updated").count()
                XCTAssertEqual(audits, 0)
            }
        }
    }

    func testUnprivilegedActivationRetainsForbiddenResponse() async throws {
        try await withDB { app, org, owner, tokens, session in
            let membership = try await Membership.query(on: app.db).filter(\.$organization.$id == org.requireID())
                .filter(\.$user.$id == owner.requireID()).first()
            let row = try XCTUnwrap(membership); row.role = .member; try await row.update(on: app.db)
            try await self.put(app, org: org, tokens: tokens, session: session, expected: .forbidden)
        }
    }

    func testNewEnforcementChecksEveryOwnerAndAcceptsPreparedRoster() async throws {
        for ready in [false, true] {
            try await withDB { app, org, owner, tokens, session in
                try await self.prepare(owner, app: app, tokens: tokens)
                let second = User(email: "second-owner@example.test", name: "Second")
                try await second.create(on: app.db)
                try await Membership(userID: second.requireID(), organizationID: org.requireID(), role: .owner).create(on: app.db)
                if ready { try await self.prepare(second, app: app, tokens: tokens) }
                try await self.put(app, org: org, tokens: tokens, session: session, expected: ready ? .ok : .conflict)
                let saved = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
                XCTAssertEqual(saved?.enforced, ready)
            }
        }
    }

    func testExistingForcedOrganizationIsNotDisabledOrBlockedFromSettingsRepair() async throws {
        try await withDB { app, org, _, tokens, session in
            let saved = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
            let config = try XCTUnwrap(saved); config.enforced = true; try await config.update(on: app.db)
            try await self.put(app, org: org, tokens: tokens, session: session, expected: .ok, clientID: "repaired-client")
            let after = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
            XCTAssertEqual(after?.enforced, true); XCTAssertEqual(after?.clientID, "repaired-client")
        }
    }

    func testForcedOwnerAddAndPromotionRequirePreparedTarget() async throws {
        for direct in [false, true] {
            try await withDB { app, org, owner, tokens, _ in
                try await self.prepare(owner, app: app, tokens: tokens)
                let config = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
                let forced = try XCTUnwrap(config); forced.enforced = true; try await forced.update(on: app.db)
                let target = User(email: "target@example.test", name: "Target")
                try await target.create(on: app.db)
                if !direct { try await Membership(userID: target.requireID(), organizationID: org.requireID(), role: .member).create(on: app.db) }
                let store = FluentOrgStore(database: app.db)
                var rejected = false
                do {
                    if direct { _ = try await store.addMember(org: org.requireID(), caller: owner.requireID(), targetUserID: target.requireID(), role: .owner) }
                    else { _ = try await store.changeRole(org: org.requireID(), caller: owner.requireID(), targetUserID: target.requireID(), newRole: .owner) }
                    XCTFail("Unprepared target received forced-SSO ownership")
                } catch { rejected = true; XCTAssertEqual((error as? RegistryAbort)?.problem.status, 409) }
                if !rejected { return }
                let before = try await Membership.query(on: app.db).filter(\.$organization.$id == org.requireID()).filter(\.$user.$id == target.requireID()).first()
                XCTAssertEqual(before?.role, direct ? nil : .member)
                try await self.prepare(target, app: app, tokens: tokens)
                if direct { _ = try await store.addMember(org: org.requireID(), caller: owner.requireID(), targetUserID: target.requireID(), role: .owner) }
                else { _ = try await store.changeRole(org: org.requireID(), caller: owner.requireID(), targetUserID: target.requireID(), newRole: .owner) }
                let after = try await Membership.query(on: app.db).filter(\.$organization.$id == org.requireID()).filter(\.$user.$id == target.requireID()).first()
                XCTAssertEqual(after?.role, .owner)
            }
        }
    }

    func testLegacyUnpreparedOwnerBlocksNewGrantButExistingOwnerNoopRemainsIdempotent() async throws {
        try await withDB { app, org, owner, tokens, _ in
            let saved = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
            let config = try XCTUnwrap(saved); config.enforced = true; try await config.update(on: app.db)
            let target = User(email: "ready-target@example.test", name: "Ready")
            try await target.create(on: app.db); try await self.prepare(target, app: app, tokens: tokens)
            let store = FluentOrgStore(database: app.db)
            do {
                _ = try await store.addMember(org: org.requireID(), caller: owner.requireID(), targetUserID: target.requireID(), role: .owner)
                XCTFail("Unprepared current owner was ignored")
            } catch { XCTAssertEqual((error as? RegistryAbort)?.problem.status, 409) }
            let unchanged = try await store.changeRole(org: org.requireID(), caller: owner.requireID(), targetUserID: owner.requireID(), newRole: .owner)
            XCTAssertFalse(unchanged.changed)
        }
    }

    func testNewEnforcementAndAuthenticatorRemovalCannotBothCommit() async throws {
        try await withDB { app, org, owner, tokens, session in
            try await self.prepare(owner, app: app, tokens: tokens)
            let userID = try owner.requireID(), orgID = try org.requireID()
            let savedFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == userID).first()
            let factor = try XCTUnwrap(savedFactor)
            let code = TOTP.code(secret: try tokens.openTOTP(factor.encryptedSecret, userID: userID),
                step: Int64(Date().timeIntervalSince1970 / 30))
            func activate() async -> String {
                do {
                    let response = try await app.sendRequest(.PUT, "api/orgs/\(orgID)/sso", beforeRequest: { req async throws in
                        req.headers.replaceOrAdd(name: .host, value: "console.fixture.invalid")
                        req.headers.replaceOrAdd(name: .origin, value: "https://console.fixture.invalid")
                        req.headers.cookie = [SessionCookie.name: .init(string: session)]; req.addCSRF(hasher: tokens)
                        try req.content.encode(Settings(enforced: true, client_id: "registry"))
                    })
                    if response.status == .ok { return "enforced" }
                    let problem = try JSONDecoder().decode(RegistryProblem.self, from: Data(response.body.readableBytesView))
                    return response.status == .conflict && problem.type.hasSuffix("/sso-emergency-preparation-required") ? "unprepared" : "unexpected-status:\(response.status)"
                } catch { return "unexpected:\(String(reflecting: error))" }
            }
            func removeFactor() async -> String {
                do {
                    try await AccountSecurityStore(database: app.db, tokens: tokens).disable(userID: userID,
                        password: "admission-password-fixture", code: code, passwords: BcryptPasswordHasher(cost: 4))
                    return "removed"
                } catch let error as Abort where error.status == .forbidden { return "forbidden" }
                catch { return "unexpected:\(String(reflecting: error))" }
            }
            async let activation = activate()
            async let removal = removeFactor()
            let results = await [activation, removal].sorted()
            XCTAssertTrue(results == ["enforced", "forbidden"] || results == ["removed", "unprepared"], "\(results)")
            let config = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == orgID).first()
            let remainingFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == userID).first()
            XCTAssertEqual(config?.enforced == true, remainingFactor?.confirmedAt != nil)
        }
    }

    func testOwnerPromotionAndAuthenticatorRemovalCannotBothCommit() async throws {
        try await withDB { app, org, owner, tokens, _ in
            try await self.prepare(owner, app: app, tokens: tokens)
            let saved = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
            let config = try XCTUnwrap(saved); config.enforced = true; try await config.update(on: app.db)
            let target = User(email: "racing-target@example.test", name: "Target")
            try await target.create(on: app.db); try await self.prepare(target, app: app, tokens: tokens)
            let id = try target.requireID(), orgID = try org.requireID(), ownerID = try owner.requireID()
            try await Membership(userID: id, organizationID: orgID, role: .member).create(on: app.db)
            let savedFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == id).first()
            let factor = try XCTUnwrap(savedFactor)
            let secret = try tokens.openTOTP(factor.encryptedSecret, userID: id)
            let code = TOTP.code(secret: secret, step: Int64(Date().timeIntervalSince1970 / 30))
            func promote() async -> String {
                do {
                    _ = try await FluentOrgStore(database: app.db).changeRole(org: orgID, caller: ownerID, targetUserID: id, newRole: .owner)
                    return "promoted"
                } catch let error as RegistryAbort where error.problem.type.hasSuffix("/sso-emergency-preparation-required") { return "unprepared" }
                catch { return "unexpected:\(String(reflecting: error))" }
            }
            func removeFactor() async -> String {
                do {
                    try await AccountSecurityStore(database: app.db, tokens: tokens).disable(userID: id,
                        password: "admission-password-fixture", code: code, passwords: BcryptPasswordHasher(cost: 4))
                    return "removed"
                } catch let error as Abort where error.status == .forbidden { return "forbidden" }
                catch { return "unexpected:\(String(reflecting: error))" }
            }
            async let promotion = promote()
            async let removal = removeFactor()
            let results = await [promotion, removal].sorted()
            XCTAssertTrue(results == ["forbidden", "promoted"] || results == ["removed", "unprepared"], "\(results)")
            let membership = try await Membership.query(on: app.db).filter(\.$organization.$id == orgID).filter(\.$user.$id == id).first()
            let remainingFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == id).first()
            XCTAssertEqual(membership?.role == .owner, remainingFactor?.confirmedAt != nil)
        }
    }

    func testAdmissionBlocksCredentialWritesButPermitsAuditForeignKeyLocks() async throws {
        try await withDB { app, org, owner, tokens, _ in
            try await self.prepare(owner, app: app, tokens: tokens)
            let orgID = try org.requireID(), userID = try owner.requireID()
            try await app.db.transaction { tx in
                let snapshot = try await SSOEmergencyPolicy.lockAccounts(orgID, caller: userID, on: tx)
                try await SSOController.lock(orgID, on: tx)
                try await SSOEmergencyPolicy.requirePrepared(orgID, snapshot: snapshot, on: tx, path: "/fixture")
                try await app.db.transaction { auditDB in
                    let sql = try PublishJobs.sql(auditDB)
                    try await sql.raw("SET LOCAL lock_timeout = '250ms'").run()
                    try await sql.raw("SELECT id FROM users WHERE id = \(bind: userID) FOR KEY SHARE").run()
                    try await AuditEvent(organizationID: orgID, organizationLabel: "fixture", actorID: userID,
                        actorLabel: "fixture", action: "fixture.lock.compatibility", subject: "fixture", outcome: .success).create(on: auditDB)
                }
                do {
                    try await app.db.transaction { credentialDB in
                        try await PublishJobs.sql(credentialDB).raw("SET LOCAL lock_timeout = '250ms'").run()
                        _ = try await AccountSecurityStore.lockUser(userID, on: credentialDB)
                    }
                    XCTFail("Credential mutation acquired a lock while admission was still open")
                } catch { XCTAssertTrue(String(reflecting: error).contains("55P03"), "Expected lock_not_available, received \(String(reflecting: error))") }
            }
        }
    }

    func testForcedOwnerCanAuthorizeCredentialAdditionAfterEmergencyReauthentication() async throws {
        for action in [AccountCredentialAction.registerPasskey, .link(.github)] {
            try await withDB { app, org, owner, tokens, session in
                try await self.prepare(owner, app: app, tokens: tokens)
                let saved = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
                let config = try XCTUnwrap(saved); config.enforced = true; try await config.update(on: app.db)
                let userID = try owner.requireID()
                let store = AccountActionProofStore(database: app.db, tokens: tokens,
                    policy: .init(relyingPartyID: "console.fixture.invalid", socialRevisions: [.github: String(repeating: "a", count: 64)]))
                let binding = AccountActionBinding(intentID: UUID(), action: action, sessionHash: tokens.hash(session),
                    bindingHash: tokens.hash("fixture-browser-binding"), origin: "https://console.fixture.invalid", locale: "en")
                let missingMFA = try await store.passwordProof(userID: userID, binding: binding, currentPassword: "admission-password-fixture",
                    code: nil, recoveryCode: nil, passwords: BcryptPasswordHasher(cost: 4))
                XCTAssertNil(missingMFA)
                let savedFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == userID).first()
                let factor = try XCTUnwrap(savedFactor)
                let code = TOTP.code(secret: try tokens.openTOTP(factor.encryptedSecret, userID: userID),
                    step: Int64(Date().timeIntervalSince1970 / 30))
                let issued = try await store.passwordProof(userID: userID, binding: binding, currentPassword: "admission-password-fixture",
                    code: code, recoveryCode: nil, passwords: BcryptPasswordHasher(cost: 4))
                let proof = try XCTUnwrap(issued)
                do {
                    let result = try await store.withProof(token: proof, userID: userID, binding: binding,
                        newSessionHash: tokens.generate().hash) { _, _ in true }
                    XCTAssertTrue(result.value)
                } catch {
                    XCTFail("Fresh emergency reauthentication must permit credential addition: \(String(reflecting: error))")
                    return
                }
                let after = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
                let retainedUser = try await User.find(userID, on: app.db)
                let retainedFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == userID).first()
                XCTAssertEqual(after?.enforced, true); XCTAssertNotNil(retainedUser?.passwordHash); XCTAssertNotNil(retainedFactor?.confirmedAt)
            }
        }
    }

    func testForcedMemberCannotUseLocalPasswordAsActionProof() async throws {
        try await withDB { app, org, owner, tokens, session in
            try await self.prepare(owner, app: app, tokens: tokens)
            let saved = try await OrganizationSSO.query(on: app.db).filter(\.$organization.$id == org.requireID()).first()
            let config = try XCTUnwrap(saved); config.enforced = true; try await config.update(on: app.db)
            let userID = try owner.requireID()
            let savedMembership = try await Membership.query(on: app.db).filter(\.$organization.$id == org.requireID()).filter(\.$user.$id == userID).first()
            let membership = try XCTUnwrap(savedMembership); membership.role = .member; try await membership.update(on: app.db)
            let store = AccountActionProofStore(database: app.db, tokens: tokens,
                policy: .init(relyingPartyID: "console.fixture.invalid", socialRevisions: [:]))
            let binding = AccountActionBinding(intentID: UUID(), action: .registerPasskey, sessionHash: tokens.hash(session),
                bindingHash: tokens.hash("fixture-browser-binding"), origin: "https://console.fixture.invalid", locale: "en")
            let savedFactor = try await UserTOTP.query(on: app.db).filter(\.$user.$id == userID).first()
            let factor = try XCTUnwrap(savedFactor)
            let code = TOTP.code(secret: try tokens.openTOTP(factor.encryptedSecret, userID: userID),
                step: Int64(Date().timeIntervalSince1970 / 30))
            let proof = try await store.passwordProof(userID: userID, binding: binding, currentPassword: "admission-password-fixture",
                code: code, recoveryCode: nil, passwords: BcryptPasswordHasher(cost: 4))
            XCTAssertNil(proof)
        }
    }
}
