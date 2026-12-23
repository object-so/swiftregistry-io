import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
import Crypto
@testable import RegistryAPI
@testable import RegistryCore

/// Uses the same opt-in disposable PostgreSQL harness as AccountActionTokenDBTests. Never run against a retained DB.
final class AccountTeamSecurityDBTests: XCTestCase {
    private func withDB(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else {
            throw XCTSkip("Account/team PostgreSQL integration tests are not enabled.")
        }
        let app = try await Application.make(.testing)
        app.dashboardOrigins = try DashboardOrigins(primary: URL(string: "https://console.fixture.invalid")!)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            app.tokenHasher = try TokenHasher(pepper: "account-team-fixture")
            app.passwordHasher = BcryptPasswordHasher(cost: 4)
            configureSessionStore(app)
            app.userDirectoryFactory = { req in FluentUserDirectory(database: req.db) }
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: AuthController())
            try await body(app)
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
    }
    private func user(_ app: Application, _ email: String) async throws -> User {
        let hash = try await BcryptPasswordHasher(cost: 4).hash("current-password-fixture")
        let user = User(email: email, name: "Fixture", passwordHash: hash)
        try await user.create(on: app.db)
        return user
    }
    func testChallengeContextMigrationPreservesLegacyRowsAndRevertsWithoutDeletingChallenges() async throws {
        try await withDB { app in
            let account = try await self.user(app, "challenge-context@example.com")
            let userID = try account.requireID()
            try await app.db.transaction { tx in
                let migration = AddAuthenticationChallengeContext()
                try await migration.revert(on: tx)
                let sql = try XCTUnwrap(tx as? any SQLDatabase)
                let id = UUID(), expiry = Date().addingTimeInterval(300)
                try await sql.raw("""
                    INSERT INTO authentication_challenges
                      (id, user_id, token_hash, binding_hash, purpose, expires_at, attempts)
                    VALUES (\(bind: id), \(bind: userID), \(bind: String(repeating: "a", count: 64)),
                      \(bind: String(repeating: "b", count: 64)), 'totp', \(bind: expiry), 0)
                    """).run()
                try await migration.prepare(on: tx)
                let legacyRow = try await AuthenticationChallenge.find(id, on: tx)
                let legacy = try XCTUnwrap(legacyRow)
                XCTAssertNil(legacy.context)
                XCTAssertEqual(legacy.purpose, "totp")
                let opaque = Data([0, 255, 1, 128])
                legacy.context = opaque
                try await legacy.save(on: tx)
                let savedRow = try await AuthenticationChallenge.find(id, on: tx)
                let saved = try XCTUnwrap(savedRow)
                XCTAssertEqual(saved.context, opaque)
                try await migration.revert(on: tx)
                let count = try await sql.raw("SELECT COUNT(*) AS count FROM authentication_challenges WHERE id = \(bind: id)")
                    .first(decoding: ChallengeCount.self)
                XCTAssertEqual(count?.count, 1)
                try await migration.prepare(on: tx)
                let restoredRow = try await AuthenticationChallenge.find(id, on: tx)
                let restored = try XCTUnwrap(restoredRow)
                XCTAssertNil(restored.context)
                XCTAssertEqual(restored.tokenHash, String(repeating: "a", count: 64))
            }
        }
    }
    private struct ChallengeCount: Decodable { let count: Int }
    private func rejects(_ status: HTTPStatus, _ action: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await action(); XCTFail("Expected rejection", file: file, line: line) }
        catch { XCTAssertEqual((error as? any AbortError)?.status, status, file: file, line: line) }
    }
    private func enroll(_ app: Application, user: User, now: Date) async throws -> (AccountSecurityStore, Data, [String]) {
        let tokens = try XCTUnwrap(app.tokenHasher)
        let store = AccountSecurityStore(database: app.db, tokens: tokens)
        _ = try await store.setup(userID: user.requireID(), currentPassword: "current-password-fixture", passwords: BcryptPasswordHasher(cost: 4))
        let saved = try await UserTOTP.query(on: app.db).filter(\.$user.$id == user.requireID()).first()
        let row = try XCTUnwrap(saved)
        let secret = try tokens.openTOTP(row.encryptedSecret, userID: user.requireID())
        let code = TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30))
        let codes = try await store.confirm(userID: user.requireID(), code: code, currentPassword: "current-password-fixture", passwords: BcryptPasswordHasher(cost: 4), now: now)
        return (store, secret, codes)
    }
    func testInvitationSingleUseExpiryEmailTenantAndRoleIsolation() async throws {
        try await withDB { app in
            let owner = try await self.user(app, "owner@example.com"), other = try await self.user(app, "other@example.com")
            let recipient = try await self.user(app, "recipient@example.com")
            let org = try Organization(name: "Fixture", slug: "invitation-fixture")
            try await org.create(on: app.db)
            let orgID = try org.requireID(), ownerID = try owner.requireID(), recipientID = try recipient.requireID()
            try await Membership(userID: ownerID, organizationID: orgID, role: .owner).create(on: app.db)
            let otherOrg = try Organization(name: "Other", slug: "other-fixture")
            try await otherOrg.create(on: app.db)
            try await Membership(userID: other.requireID(), organizationID: otherOrg.requireID(), role: .owner).create(on: app.db)
            let tokens = try XCTUnwrap(app.tokenHasher), store = InvitationStore(database: app.db)
            // DB의 마이크로초 왕복에서 만료 시각이 밀리지 않도록 초 단위로 맞춘다.
            let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            let first = tokens.generate(), second = tokens.generate()
            await self.rejects(.notFound) { _ = try await store.create(org: orgID, caller: other.requireID(), email: recipient.email, role: "member", tokenHash: first.hash) }
            await self.rejects(.unprocessableEntity) { _ = try await store.create(org: orgID, caller: ownerID, email: recipient.email, role: "owner", tokenHash: first.hash) }
            _ = try await store.create(org: orgID, caller: ownerID, email: recipient.email, role: "member", tokenHash: first.hash, now: now)
            await self.rejects(.notFound) { try await store.accept(userID: other.requireID(), tokenHash: first.hash, now: now) }
            _ = try await store.create(org: orgID, caller: ownerID, email: recipient.email, role: "admin", tokenHash: second.hash, now: now)
            await self.rejects(.notFound) { try await store.accept(userID: recipientID, tokenHash: first.hash, now: now) }
            await self.rejects(.notFound) { try await store.accept(userID: recipientID, tokenHash: second.hash, now: now.addingTimeInterval(7 * 86400)) }
            let recipientSession = tokens.generate()
            try await Session(userID: recipientID, tokenHash: recipientSession.hash, expiresAt: now.addingTimeInterval(3600)).create(on: app.db)
            struct Acceptance: Content { let token: String }
            try await app.test(.POST, "api/invitations/accept", beforeRequest: { req in
                try req.content.encode(Acceptance(token: second.plaintext))
                req.headers.cookie = [SessionCookie.name: .init(string: recipientSession.plaintext)]
                req.addCSRF(hasher: tokens, production: false)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .forbidden)
                let problem = try? JSONDecoder().decode(RegistryProblem.self, from: Data(res.body.readableBytesView))
                XCTAssertEqual(problem?.detail, "이메일 인증이 필요합니다")
            })
            let proof = try AccountEmailVerification(userID: recipientID, email: "old@example.com", verifiedAt: now)
            try await proof.create(on: app.db)
            await self.rejects(.forbidden) { try await store.accept(userID: recipientID, tokenHash: second.hash, now: now) }
            proof.email = recipient.email
            try await proof.update(on: app.db)
            try await store.accept(userID: recipientID, tokenHash: second.hash, now: now)
            await self.rejects(.notFound) { try await store.accept(userID: recipientID, tokenHash: second.hash, now: now) }
            let membership = try await Membership.query(on: app.db).filter(\.$user.$id == recipientID).filter(\.$organization.$id == orgID).first()
            XCTAssertEqual(membership?.role, .admin)
            let auditCount = try await AuditEvent.query(on: app.db).filter(\.$action == "org.invitation.accepted").count()
            XCTAssertEqual(auditCount, 1)
        }
    }
    func testRecoveryCodeSingleUseAndTOTPReplayAndPendingFiveFailures() async throws {
        try await withDB { app in
            let user = try await self.user(app, "totp@example.com"), tokens = try XCTUnwrap(app.tokenHasher)
            let id = try user.requireID(), now = Date()
            let (store, secret, codes) = try await self.enroll(app, user: user, now: now)
            XCTAssertEqual(codes.count, 10); XCTAssertEqual(Set(codes).count, 10)
            let hash = try XCTUnwrap(user.passwordHash)
            func pending() async throws -> String {
                let result = try await store.passwordLogin(userID: id, expectedHash: hash, session: .init(userID: id, tokenHash: tokens.generate().hash, expiresAt: now.addingTimeInterval(3600)))
                guard case let .pending(token) = result else { throw Abort(.internalServerError) }
                return token
            }
            let token = try await pending()
            let replay = try await store.finishPending(token: token, code: TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30)), recoveryCode: nil, sessionHash: tokens.generate().hash, now: now)
            XCTAssertNil(replay, "Confirmation code cannot be replayed at login")
            let accepted = try await store.finishPending(token: token, code: nil, recoveryCode: codes[0], sessionHash: tokens.generate().hash, now: now)
            XCTAssertNotNil(accepted)
            let reused = try await store.finishPending(token: token, code: nil, recoveryCode: codes[0], sessionHash: tokens.generate().hash, now: now)
            XCTAssertNil(reused)
            let secondToken = try await pending()
            let reusedCode = try await store.finishPending(token: secondToken, code: nil, recoveryCode: codes[0], sessionHash: tokens.generate().hash, now: now)
            XCTAssertNil(reusedCode)
            for _ in 0..<4 {
                let rejected = try await store.finishPending(token: secondToken, code: "invalid", recoveryCode: nil, sessionHash: tokens.generate().hash, now: now)
                XCTAssertNil(rejected)
            }
            let row = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(secondToken)).first()
            XCTAssertNil(row, "Fifth failed attempt must persist deletion")
            let afterFive = try await store.finishPending(token: secondToken, code: nil, recoveryCode: codes[1], sessionHash: tokens.generate().hash, now: now)
            XCTAssertNil(afterFive)
            let sixthToken = try await pending()
            let sixth = try await store.finishPending(token: sixthToken, code: nil, recoveryCode: codes[1], sessionHash: tokens.generate().hash, now: now)
            XCTAssertNil(sixth, "A new challenge must not bypass the user lock")
            let locked = try await UserTOTP.query(on: app.db).filter(\.$user.$id == id).first()
            XCTAssertEqual(locked?.failedAttempts, 5)
            XCTAssertEqual(try XCTUnwrap(locked?.lockedUntil).timeIntervalSince1970, now.addingTimeInterval(900).timeIntervalSince1970, accuracy: 0.001)
            let unlockedTime = now.addingTimeInterval(901)
            let fresh = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(sixthToken)).first()
            fresh?.expiresAt = unlockedTime.addingTimeInterval(300)
            try await fresh?.update(on: app.db)
            let unlocked = try await store.finishPending(token: sixthToken, code: TOTP.code(secret: secret, step: Int64(unlockedTime.timeIntervalSince1970 / 30)), recoveryCode: nil, sessionHash: tokens.generate().hash, now: unlockedTime)
            XCTAssertNotNil(unlocked)
            let reset = try await UserTOTP.query(on: app.db).filter(\.$user.$id == id).first()
            XCTAssertEqual(reset?.failedAttempts, 0)
            XCTAssertNil(reset?.lockedUntil)
            let deniedCount = try await AuditEvent.query(on: app.db).filter(\.$action == "auth.login.failed").filter(\.$outcomeRaw == "denied").count()
            XCTAssertEqual(deniedCount, 9)
            // 대기 챌린지는 실제 시각으로 만료를 정하므로, 발급 직후 시각 기준으로 만료를 확인한다(느린 실행에서도 결정적).
            let expired = try await pending()
            let issuedAt = Date()
            let afterExpiry = try await store.finishPending(token: expired, code: nil, recoveryCode: codes[1], sessionHash: tokens.generate().hash, now: issuedAt.addingTimeInterval(301))
            XCTAssertNil(afterExpiry)
        }
    }
    func testTOTPFailuresSurviveEveryChallengeReissue() async throws {
        try await withDB { app in
            let user = try await self.user(app, "reissue@example.com"), tokens = try XCTUnwrap(app.tokenHasher)
            let now = Date(), id = try user.requireID()
            let (store, secret, _) = try await self.enroll(app, user: user, now: now)
            for attempt in 1...6 {
                let login = try await store.passwordLogin(userID: id, expectedHash: XCTUnwrap(user.passwordHash),
                    session: .init(userID: id, tokenHash: tokens.generate().hash, expiresAt: now.addingTimeInterval(3600)))
                guard case let .pending(token) = login else { throw Abort(.internalServerError) }
                let code = attempt == 6 ? TOTP.code(secret: secret, step: Int64(now.addingTimeInterval(30).timeIntervalSince1970 / 30)) : "invalid"
                let actor = try await store.finishPending(token: token, code: code, recoveryCode: nil,
                    sessionHash: tokens.generate().hash, now: now.addingTimeInterval(30))
                XCTAssertNil(actor)
            }
            let row = try await UserTOTP.query(on: app.db).filter(\.$user.$id == id).first()
            XCTAssertEqual(row?.failedAttempts, 5)
            XCTAssertEqual(try XCTUnwrap(row?.lockedUntil).timeIntervalSince1970, now.addingTimeInterval(930).timeIntervalSince1970, accuracy: 0.001)
        }
    }

    func testPasswordOnlyLoginCannotIssueSessionWhenTOTPEnabled() async throws {
        try await withDB { app in
            let user = try await self.user(app, "login@example.com")
            _ = try await self.enroll(app, user: user, now: Date())
            let tokens = try XCTUnwrap(app.tokenHasher)
            try await app.test(.POST, "api/auth/login", beforeRequest: { req in
                try req.content.encode(LoginRequest(email: user.email, password: "current-password-fixture"))
                req.addCSRF(hasher: tokens, production: false)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .accepted)
                XCTAssertNil(res.headers.setCookie?[SessionCookie.name])
                XCTAssertNotNil(res.headers.setCookie?["swr_2fa"])
                XCTAssertTrue(res.body.string.contains("requiresTOTP"))
            })
            let sessions = try await Session.query(on: app.db).filter(\.$user.$id == user.requireID()).count()
            XCTAssertEqual(sessions, 0)
            do {
                _ = try await FluentSessionStore(database: app.db).createForLogin(.init(userID: user.requireID(), tokenHash: tokens.generate().hash, expiresAt: Date().addingTimeInterval(3600)), expectedPasswordHash: XCTUnwrap(user.passwordHash))
                XCTFail("Legacy session seam cannot bypass TOTP")
            } catch { XCTAssertEqual(error as? SessionStoreError, .secondFactorRequired) }
        }
    }
    func testSoleOwnerDeletionConflictAndPasswordChangeRevokesOnlyOtherSessions() async throws {
        try await withDB { app in
            let owner = try await self.user(app, "owner@example.com"), other = try await self.user(app, "other@example.com")
            let tokens = try XCTUnwrap(app.tokenHasher), store = AccountSecurityStore(database: app.db, tokens: tokens)
            let org = try Organization(name: "Fixture", slug: "owner-fixture")
            try await org.create(on: app.db)
            let id = try owner.requireID()
            try await Membership(userID: id, organizationID: org.requireID(), role: .owner).create(on: app.db)
            await self.rejects(.conflict) { try await store.deleteAccount(userID: id, password: "current-password-fixture", passwords: BcryptPasswordHasher(cost: 4)) }
            let keep = tokens.generate(), revoke = tokens.generate(), unrelated = tokens.generate()
            for (userID, hash) in [(id, keep.hash), (id, revoke.hash), (try other.requireID(), unrelated.hash)] {
                try await Session(userID: userID, tokenHash: hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            }
            try await store.changePassword(userID: id, current: "current-password-fixture", new: "new-password-fixture", keepSessionHash: keep.hash, passwords: BcryptPasswordHasher(cost: 4))
            let remaining = try await Session.query(on: app.db).all().map(\.tokenHash)
            XCTAssertEqual(Set(remaining), Set([keep.hash, unrelated.hash]))
            try await Membership(userID: other.requireID(), organizationID: org.requireID(), role: .owner).create(on: app.db)
            try await store.deleteAccount(userID: id, password: "new-password-fixture", passwords: BcryptPasswordHasher(cost: 4))
            let deleted = try await User.find(id, on: app.db)
            XCTAssertNil(deleted)
        }
    }
    func testInvitationWithoutMailIsCreatedWithoutLeakingTheToken() async throws {
        try await withDB { app in
            let user = try await self.user(app, "mail-owner@example.com")
            let org = try Organization(name: "Mail fixture", slug: "mail-fixture")
            try await org.create(on: app.db)
            let id = try user.requireID(), orgID = try org.requireID(), tokens = try XCTUnwrap(app.tokenHasher)
            try await Membership(userID: id, organizationID: orgID, role: .owner).create(on: app.db)
            let session = tokens.generate()
            try await Session(userID: id, tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            struct Invite: Content { let email: String; let role: String }
            try await app.test(.POST, "api/orgs/\(orgID)/invitations", beforeRequest: { req in
                try req.content.encode(Invite(email: "invited@example.com", role: "member"))
                req.headers.cookie = [SessionCookie.name: .init(string: session.plaintext)]
                req.addCSRF(hasher: tokens, production: false)
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .created)
                XCTAssertTrue(res.body.string.contains("\"delivered\":false"))
                XCTAssertFalse(res.body.string.contains("token"))
            })
        }
    }

    func testTOTPEnrollmentRequiresCurrentPasswordAndPasskeysRequireProofIntent() async throws {
        try await withDB { app in
            let user = try await self.user(app, "reauth@example.com")
            let tokens = try XCTUnwrap(app.tokenHasher), session = tokens.generate()
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            struct PasswordBody: Content { let currentPassword: String?; let code: String }
            for path in ["api/account/totp/setup", "api/account/totp/confirm"] {
                for password in [nil, "wrong-password"] as [String?] {
                    try await app.test(.POST, path, beforeRequest: { req in
                        try req.content.encode(PasswordBody(currentPassword: password, code: "123456"))
                        req.headers.cookie = [SessionCookie.name: .init(string: session.plaintext)]
                        req.addCSRF(hasher: tokens, production: false)
                        req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                    }, afterResponse: { res async in XCTAssertEqual(res.status, .unauthorized) })
                }
            }
            for path in ["api/account/passkeys/options", "api/account/passkeys"] {
                for password in [nil, "wrong-password", "current-password-fixture"] as [String?] {
                    try await app.test(.POST, path, beforeRequest: { req in
                        try req.content.encode(PasswordBody(currentPassword: password, code: "123456"))
                        req.headers.cookie = [SessionCookie.name: .init(string: session.plaintext)]
                        req.addCSRF(hasher: tokens, production: false)
                        req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: try user.requireID().uuidString)
                    }, afterResponse: { res async in XCTAssertEqual(res.status, .badRequest) })
                }
            }
            let keys = try await UserPasskey.query(on: app.db).filter(\.$user.$id == user.requireID()).count()
            XCTAssertEqual(keys, 0, "Even a valid password must not replace an action-bound proof intent")
            let store = AccountSecurityStore(database: app.db, tokens: tokens)
            _ = try await store.setup(userID: user.requireID(), currentPassword: "current-password-fixture", passwords: BcryptPasswordHasher(cost: 4))
            for password in [nil, "wrong-password"] as [String?] {
                await self.rejects(.unauthorized) {
                    _ = try await store.confirm(userID: user.requireID(), code: "123456", currentPassword: password, passwords: BcryptPasswordHasher(cost: 4))
                }
            }
            user.passwordHash = nil
            try await user.update(on: app.db)
            await self.rejects(.unauthorized) {
                _ = try await store.setup(userID: user.requireID(), currentPassword: "current-password-fixture", passwords: BcryptPasswordHasher(cost: 4))
            }
        }
    }

    func testTOTPMailFailureDoesNotRollBackEnrollment() async throws {
        try await withDB { app in
            let user = try await self.user(app, "notice@example.com"), tokens = try XCTUnwrap(app.tokenHasher)
            let id = try user.requireID(), session = tokens.generate()
            let sender = FailingSecurityNoticeSender()
            app.invitationMailSender = sender
            try await Session(userID: id, tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            let store = AccountSecurityStore(database: app.db, tokens: tokens)
            _ = try await store.setup(userID: id, currentPassword: "current-password-fixture", passwords: BcryptPasswordHasher(cost: 4))
            let saved = try await UserTOTP.query(on: app.db).filter(\.$user.$id == id).first()
            let secret = try tokens.openTOTP(XCTUnwrap(saved).encryptedSecret, userID: id)
            let code = TOTP.code(secret: secret, step: Int64(Date().timeIntervalSince1970 / 30))
            struct Confirmation: Content { let code: String; let currentPassword: String }
            try await app.test(.POST, "api/account/totp/confirm", beforeRequest: { req in
                try req.content.encode(Confirmation(code: code, currentPassword: "current-password-fixture"))
                req.headers.cookie = [SessionCookie.name: .init(string: session.plaintext)]
                req.addCSRF(hasher: tokens, production: false)
                req.headers.replaceOrAdd(name: AccountContextGuard.headerName, value: id.uuidString)
            }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
            let attempts = await sender.attempts
            XCTAssertEqual(attempts, 1)
            let enabled = try await UserTOTP.query(on: app.db).filter(\.$user.$id == id).first()
            XCTAssertNotNil(enabled?.confirmedAt)
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "account.totp.enabled").all()
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events.first?.outcome, .success)
        }
    }

    func testPasskeyMigrationRequiresExplicitOriginalRPAndPreservesLegacyWriters() async throws {
        try await withDB { app in
            let user = try await self.user(app, "passkey-backfill@example.invalid")
            let userID = try user.requireID(), id = UUID(), bytes = Data([1, 2, 3])
            let created = Date(timeIntervalSince1970: 1_700_000_000)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await AddPasskeyRelyingParty().revert(on: app.db)
            try await sql.raw("""
                INSERT INTO user_passkeys (id,user_id,credential_id,public_key,sign_count,name,created_at)
                VALUES (\(bind: id),\(bind: userID),'legacy-key',\(bind: bytes),37,'Legacy fixture',\(bind: created))
                """).run()
            do {
                try await AddPasskeyRelyingParty().prepare(on: app.db)
                XCTFail("Existing credentials must not inherit the new application RP")
            } catch { XCTAssertEqual(error as? PasskeyRelyingPartyMigrationError, .originalRPRequired) }
            do {
                try await AddPasskeyRelyingParty(originalRPID: "app.fixture.invalid/path").prepare(on: app.db)
                XCTFail("The explicit original RP must be a host, not a URL or path")
            } catch { XCTAssertEqual(error as? PasskeyRelyingPartyMigrationError, .invalidOriginalRP) }
            let column = try await sql.raw("SELECT COUNT(*) AS count FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='user_passkeys' AND column_name='relying_party_id'").first()
            XCTAssertEqual(try column?.decode(column: "count", as: Int.self), 0)
            try await AddPasskeyRelyingParty(originalRPID: "app.fixture.invalid").prepare(on: app.db)
            let row = try await UserPasskey.find(id, on: app.db)
            XCTAssertEqual(row?.relyingPartyID, "app.fixture.invalid")
            XCTAssertEqual(row?.publicKey, bytes)
            XCTAssertEqual(row?.signCount, 37)
            XCTAssertEqual(row?.name, "Legacy fixture")
            XCTAssertEqual(row?.createdAt, created)
            let oldWriterID = UUID()
            try await sql.raw("""
                INSERT INTO user_passkeys (id,user_id,credential_id,public_key,sign_count,name,created_at)
                VALUES (\(bind: oldWriterID),\(bind: userID),'legacy-writer-key',\(bind: bytes),0,'Old writer',\(bind: created))
                """).run()
            let oldWriter = try await UserPasskey.find(oldWriterID, on: app.db)
            XCTAssertEqual(oldWriter?.relyingPartyID, "app.fixture.invalid")
        }
    }

    func testPasskeyRegistrationCannotBeReusedInANewRPWithoutReregistration() async throws {
        try await withDB { app in
            let user = try await self.user(app, "passkey-realm@example.invalid")
            let userID = try user.requireID(), controller = PasskeyController()
            let actor = AuthenticatedActor(userID: userID, email: user.email, name: user.name, memberships: [])
            let oldOrigin = URL(string: "https://app.fixture.invalid")!, newOrigin = URL(string: "https://console.fixture.invalid")!
            app.dashboardOrigins = try DashboardOrigins(primary: oldOrigin)
            let softwareKey = P256.Signing.PrivateKey(), credentialID = Data("old-rp-fixture".utf8)
            func request(_ origin: URL, binding: String? = nil) -> Request {
                let req = Request(application: app, on: app.eventLoopGroup.next())
                req.headers.replaceOrAdd(name: .host, value: origin.host!)
                req.authenticatedActor = actor
                var cookies: HTTPCookies = [SessionCookie.name: .init(string: "fixture-registration-session")]
                if let binding { cookies["swr_passkey"] = .init(string: binding) }
                req.headers.cookie = cookies
                return req
            }
            let optionsRequest = request(oldOrigin)
            try optionsRequest.content.encode(EmptyPasskeyFixture())
            let optionsResponse = try await controller.registrationOptions(optionsRequest)
            let options = try optionsResponse.content.decode(PasskeyController.RegistrationOptions.self)
            let binding = try XCTUnwrap(optionsResponse.cookies["swr_passkey"]?.string)
            let registration = request(oldOrigin, binding: binding)
            try registration.content.encode(PasskeyRealmFixture.registration(key: softwareKey, credentialID: credentialID,
                challenge: options.challenge, origin: oldOrigin))
            let registered = try await controller.register(registration)
            XCTAssertEqual(registered, .created)
            let savedRow = try await UserPasskey.query(on: app.db).first()
            let saved = try XCTUnwrap(savedRow)
            let originalPublicKey = saved.publicKey

            app.dashboardOrigins = try DashboardOrigins(primary: newOrigin, legacy: oldOrigin,
                legacyUntil: Date().addingTimeInterval(300))
            func assertion(_ origin: URL, counter: UInt32, key: P256.Signing.PrivateKey, id: Data) async throws -> Request {
                let req = request(origin)
                try req.content.encode(EmptyPasskeyFixture())
                let response = try await controller.authenticationOptions(req)
                let options = try response.content.decode(PasskeyController.AuthenticationOptions.self)
                let bound = try XCTUnwrap(response.cookies["swr_passkey"]?.string)
                let result = request(origin, binding: bound)
                try result.content.encode(PasskeyRealmFixture.assertion(key: key, credentialID: id,
                    challenge: options.challenge, origin: origin, counter: counter))
                return result
            }
            // The software authenticator can sign either RP hash; the server must enforce registration provenance.
            let oldAssertion = try await assertion(oldOrigin, counter: 1, key: softwareKey, id: credentialID)
            let oldLogin = try await controller.authenticate(oldAssertion)
            XCTAssertEqual(oldLogin.status, .ok)
            let sessionsBefore = try await RegistryCore.Session.query(on: app.db).count()
            let newAssertion = try await assertion(newOrigin, counter: 2, key: softwareKey, id: credentialID)
            await self.rejects(.unauthorized) { _ = try await controller.authenticate(newAssertion) }
            let sessionsAfter = try await RegistryCore.Session.query(on: app.db).count()
            XCTAssertEqual(sessionsAfter, sessionsBefore)
            let preservedRow = try await UserPasskey.find(saved.id, on: app.db)
            let preserved = try XCTUnwrap(preservedRow)
            XCTAssertEqual(preserved.publicKey, originalPublicKey)
            XCTAssertEqual(preserved.signCount, 1)
            XCTAssertEqual(preserved.name, "Realm fixture")
            XCTAssertEqual(preserved.relyingPartyID, "app.fixture.invalid")

            let newKey = P256.Signing.PrivateKey(), newID = Data("new-rp-fixture".utf8)
            let newOptionsRequest = request(newOrigin)
            try newOptionsRequest.content.encode(EmptyPasskeyFixture())
            let newOptionsResponse = try await controller.registrationOptions(newOptionsRequest)
            let newOptions = try newOptionsResponse.content.decode(PasskeyController.RegistrationOptions.self)
            XCTAssertFalse(newOptions.excludeCredentials.contains { $0.id == saved.credentialID })
            let newBinding = try XCTUnwrap(newOptionsResponse.cookies["swr_passkey"]?.string)
            let newRegistration = request(newOrigin, binding: newBinding)
            try newRegistration.content.encode(PasskeyRealmFixture.registration(key: newKey, credentialID: newID,
                challenge: newOptions.challenge, origin: newOrigin))
            let newRegistered = try await controller.register(newRegistration)
            XCTAssertEqual(newRegistered, .created)
            let primaryAssertion = try await assertion(newOrigin, counter: 1, key: newKey, id: newID)
            let primaryLogin = try await controller.authenticate(primaryAssertion)
            XCTAssertEqual(primaryLogin.status, .ok)
            let keys = try await UserPasskey.query(on: app.db).all()
            XCTAssertEqual(keys.count, 2)
            XCTAssertEqual(Set(keys.map(\.relyingPartyID)), ["app.fixture.invalid", "console.fixture.invalid"])
        }
    }

    func testPasskeyChallengeIsBoundAndConsumedOnce() async throws {
        try await withDB { app in
            let tokens = try XCTUnwrap(app.tokenHasher), controller = PasskeyController()
            let challenge = PasskeyController.base64(TOTP.newSecret()), binding = tokens.generate().plaintext
            let row = AuthenticationChallenge()
            row.tokenHash = tokens.hash(challenge); row.bindingHash = tokens.hash(binding)
            row.purpose = "authenticate"; row.attempts = 0; row.expiresAt = Date().addingTimeInterval(300)
            try await row.create(on: app.db)
            let request = Request(application: app, on: app.eventLoopGroup.next())
            let clientData = try JSONSerialization.data(withJSONObject: ["challenge": challenge])
            struct Payload: Content {
                struct Credential: Content {
                    struct Response: Content { let clientDataJSON: String }
                    let id: String; let response: Response
                }
                let credential: Credential
            }
            try request.content.encode(Payload(credential: .init(id: "Zml4dHVyZQ", response: .init(clientDataJSON: PasskeyController.base64(clientData)))))
            request.headers.cookie = ["swr_passkey": .init(string: "wrong-binding")]
            await self.rejects(.unauthorized) { _ = try await controller.consume(request, purpose: "authenticate", userID: nil) }
            request.headers.cookie = ["swr_passkey": .init(string: binding)]
            _ = try await controller.consume(request, purpose: "authenticate", userID: nil)
            await self.rejects(.unauthorized) { _ = try await controller.consume(request, purpose: "authenticate", userID: nil) }
        }
    }
}

private actor FailingSecurityNoticeSender: MailSending {
    private(set) var attempts = 0
    func send(to: String, subject: String, text: String) async throws {
        attempts += 1
        throw MailMessageError.unavailable
    }
}
