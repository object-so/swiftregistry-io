import XCTVapor
import Fluent
import FluentPostgresDriver
import RegistryCore
@testable import RegistryAPI

/// Opt-in disposable PostgreSQL only. Synthetic identity/key snapshots test authorization, not IdP/WebAuthn signatures.
final class AccountActionProofDBTests: XCTestCase {
    private func withDB(_ body: (Application, TokenHasher, User, String) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Account proof PostgreSQL integration is not enabled.") }
        let app = try await Application.make(.testing)
        do {
            try app.databases.use(.postgres(url: url), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "account-proof-fixture"), session = tokens.generate()
            let hash = try await BcryptPasswordHasher(cost: 4).hash("current-account-password")
            let user = User(email: "account-proof@example.com", name: "Fixture", passwordHash: hash)
            try await user.create(on: app.db)
            try await Session(userID: user.requireID(), tokenHash: session.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            try await body(app, tokens, user, session.hash)
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch {
            try? await app.autoRevert(); try? await app.asyncShutdown(); throw error
        }
    }
    private func binding(_ session: String, tokens: TokenHasher, action: AccountCredentialAction, intent: UUID = UUID()) -> AccountActionBinding {
        AccountActionBinding(intentID: intent, action: action, sessionHash: session, bindingHash: tokens.generate().hash,
            origin: "https://console.example.com", locale: "ko")
    }
    private func store(_ app: Application, _ tokens: TokenHasher, providers: [SocialLoginProvider: String] = [:]) -> AccountActionProofStore {
        AccountActionProofStore(database: app.db, tokens: tokens,
            policy: AccountCredentialPolicy(relyingPartyID: "console.example.com", socialRevisions: providers))
    }
    private func proof(_ store: AccountActionProofStore, _ userID: UUID, _ binding: AccountActionBinding) async throws -> String {
        let token = try await store.passwordProof(userID: userID, binding: binding, currentPassword: "current-account-password",
            code: nil, recoveryCode: nil, passwords: BcryptPasswordHasher(cost: 4))
        return try XCTUnwrap(token)
    }

    func testWrongIntentCannotConsumeProofAndSuccessRotatesSessionsAndRetiresProofs() async throws {
        try await withDB { app, tokens, user, session in
            let userID = try user.requireID(), store = self.store(app, tokens)
            let identity = SocialIdentity(provider: .github, subject: "123", userID: userID)
            try await identity.create(on: app.db)
            let identityID = try identity.requireID(), binding = self.binding(session, tokens: tokens, action: .unlink(identityID))
            let token = try await self.proof(store, userID, binding)
            let extra = tokens.generate()
            try await Session(userID: userID, tokenHash: extra.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            let wrong = AccountActionBinding(intentID: UUID(), action: binding.action, sessionHash: session,
                bindingHash: binding.bindingHash, origin: binding.origin, locale: binding.locale)
            do {
                let _: AccountActionProofStore.Completion<UUID> = try await store.withProof(token: token, userID: userID, binding: wrong, newSessionHash: tokens.generate().hash) { _, _ in
                    throw Abort(.internalServerError, reason: "Invalid proof reached mutation")
                }
                XCTFail("Wrong intent accepted")
            } catch { XCTAssertEqual(error as? AccountActionProofStore.Failure, .invalidProof) }
            let before = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(token)).count()
            XCTAssertEqual(before, 1)
            let rotated = tokens.generate()
            let result = try await store.withProof(token: token, userID: userID, binding: binding, newSessionHash: rotated.hash) { _, tx in
                guard let target = try await SocialIdentity.find(identityID, on: tx) else { throw Abort(.notFound) }
                try await target.delete(on: tx)
                return identityID
            }
            XCTAssertEqual(result.value, identityID); XCTAssertEqual(result.actor.userID, userID)
            let sessions = try await Session.query(on: app.db).filter(\.$user.$id == userID).all()
            XCTAssertEqual(sessions.count, 1); XCTAssertEqual(sessions.first?.tokenHash, rotated.hash)
            let remaining = try await AuthenticationChallenge.query(on: app.db).filter(\.$user.$id == userID).count()
            XCTAssertEqual(remaining, 0)
            let saved = try await SocialIdentity.find(identityID, on: app.db)
            XCTAssertNil(saved)
        }
    }

    func testPasswordCannotAuthorizeItsOwnRemovalEvenWithOldRPKeyPresent() async throws {
        try await withDB { app, tokens, user, session in
            let userID = try user.requireID(), store = self.store(app, tokens)
            let legacy = UserPasskey()
            legacy.$user.id = userID; legacy.credentialID = "legacy-fixture"; legacy.relyingPartyID = "old.example.com"
            legacy.publicKey = Data([1, 2, 3]); legacy.signCount = 0; legacy.name = "Old RP"; legacy.createdAt = Date()
            try await legacy.create(on: app.db)
            let binding = self.binding(session, tokens: tokens, action: .removePassword), token = try await self.proof(store, userID, binding)
            do {
                _ = try await store.withProof(token: token, userID: userID, binding: binding, newSessionHash: tokens.generate().hash) { current, tx in
                    current.passwordHash = nil
                    try await current.update(on: tx)
                    return true
                }
                XCTFail("Last usable method removed")
            } catch { XCTAssertEqual(error as? AccountActionProofStore.Failure, .lastCredential) }
            let saved = try await User.find(userID, on: app.db)
            XCTAssertNotNil(saved?.passwordHash)
            let stale = AccountCredentialSource.passkey(id: try legacy.requireID(), relyingPartyID: legacy.relyingPartyID,
                revision: AccountActionProofStore.passkeyRevision(legacy, tokens: tokens))
            let usable = try await store.sourceIsUsable(stale, user: user, on: app.db, now: Date())
            XCTAssertFalse(usable)
        }
    }

    func testMFADenialSurvivesNewIntentsAndLegacyDisableCannotBypassLockout() async throws {
        try await withDB { app, tokens, user, session in
            let userID = try user.requireID(), store = self.store(app, tokens), now = Date(), secret = TOTP.newSecret()
            let factor = UserTOTP()
            factor.$user.id = userID; factor.encryptedSecret = try tokens.sealTOTP(secret, userID: userID); factor.confirmedAt = now
            try await factor.create(on: app.db)
            let wrong = try XCTUnwrap(["000000", "111111", "222222", "333333"].first {
                TOTP.matchingStep(code: $0, secret: secret, now: now, lastUsedStep: nil) == nil
            })
            for _ in 0..<5 {
                let binding = self.binding(session, tokens: tokens, action: .registerPasskey)
                let result = try await store.passwordProof(userID: userID, binding: binding, currentPassword: "current-account-password",
                    code: wrong, recoveryCode: nil, passwords: BcryptPasswordHasher(cost: 4), clock: { now })
                XCTAssertNil(result)
            }
            let locked = try await UserTOTP.query(on: app.db).filter(\.$user.$id == userID).first()
            XCTAssertEqual(locked?.failedAttempts, 5); XCTAssertGreaterThan(try XCTUnwrap(locked?.lockedUntil), now)
            let correct = TOTP.code(secret: secret, step: Int64(now.timeIntervalSince1970 / 30))
            do {
                try await AccountSecurityStore(database: app.db, tokens: tokens).disable(userID: userID,
                    password: "current-account-password", code: correct, passwords: BcryptPasswordHasher(cost: 4))
                XCTFail("Legacy disable bypassed lockout")
            } catch { XCTAssertEqual((error as? any AbortError)?.status, .unauthorized) }
            let retained = try await UserTOTP.query(on: app.db).filter(\.$user.$id == userID).first()
            XCTAssertEqual(retained?.failedAttempts, 5)
            let proofs = try await AuthenticationChallenge.query(on: app.db).filter(\.$purpose == AccountChallengePurpose.proof.rawValue).count()
            XCTAssertEqual(proofs, 0)
        }
    }

    func testDisabledProviderCannotServeAsRemainingCredential() async throws {
        try await withDB { app, tokens, user, session in
            let userID = try user.requireID(), revision = tokens.generate().hash
            let identity = SocialIdentity(provider: .github, subject: "123", userID: userID)
            try await identity.create(on: app.db)
            let source = AccountCredentialSource.social(id: try identity.requireID(), provider: .github,
                revision: AccountActionProofStore.socialRevision(identity, tokens: tokens), configurationRevision: revision)
            let binding = self.binding(session, tokens: tokens, action: .removePassword)
            let active = self.store(app, tokens, providers: [.github: revision]), disabled = self.store(app, tokens)
            let token = try await app.db.transaction { tx in
                try await active.issueVerified(source: source, userID: userID, binding: binding, verifiedAt: Date(), on: tx)
            }
            do {
                _ = try await disabled.withProof(token: token, userID: userID, binding: binding, newSessionHash: tokens.generate().hash) { current, tx in
                    current.passwordHash = nil; try await current.update(on: tx); return true
                }
                XCTFail("Disabled provider allowed password removal")
            } catch { XCTAssertEqual(error as? AccountActionProofStore.Failure, .invalidProof) }
            let saved = try await User.find(userID, on: app.db)
            XCTAssertNotNil(saved?.passwordHash)
        }
    }

    func testConcurrentUseCommitsExactlyOnce() async throws {
        try await withDB { app, tokens, user, session in
            let userID = try user.requireID(), store = self.store(app, tokens)
            let identity = SocialIdentity(provider: .github, subject: "123", userID: userID)
            try await identity.create(on: app.db)
            let id = try identity.requireID(), binding = self.binding(session, tokens: tokens, action: .unlink(id))
            let token = try await self.proof(store, userID, binding)
            let finish: @Sendable (String) async -> Int = { hash in
                do {
                    _ = try await store.withProof(token: token, userID: userID, binding: binding, newSessionHash: hash) { _, tx in
                        guard let row = try await SocialIdentity.find(id, on: tx) else { throw Abort(.notFound) }
                        try await row.delete(on: tx); return id
                    }
                    return 1
                } catch let error as AccountActionProofStore.Failure where error == .invalidProof { return 0 }
                catch { return -1 }
            }
            async let first = finish(tokens.generate().hash)
            async let second = finish(tokens.generate().hash)
            let outcomes = await [first, second]
            XCTAssertEqual(outcomes.sorted(), [0, 1])
            let current = try await Session.query(on: app.db).filter(\.$user.$id == userID).count()
            XCTAssertEqual(current, 1)
        }
    }

    func testConcurrentCredentialRemovalsFromDifferentSessionsPreserveSignIn() async throws {
        try await withDB { app, tokens, user, initialSession in
            let userID = try user.requireID()
            let configurationRevision = tokens.generate().hash
            let store = self.store(app, tokens, providers: [.github: configurationRevision])
            let identity = SocialIdentity(provider: .github, subject: "credential-race-fixture", userID: userID)
            try await identity.create(on: app.db)
            let identityID = try identity.requireID()
            let key = UserPasskey()
            key.$user.id = userID
            key.credentialID = "credential-race-passkey"
            key.relyingPartyID = "console.example.com"
            key.publicKey = Data([1, 2, 3])
            key.signCount = 0
            key.name = "Fixture"
            key.createdAt = Date()
            try await key.create(on: app.db)
            let keyID = try key.requireID()

            let passwordSession = tokens.generate().hash, passkeySession = tokens.generate().hash
            for hash in [passwordSession, passkeySession] {
                try await Session(userID: userID, tokenHash: hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
            }
            let unlink = self.binding(initialSession, tokens: tokens, action: .unlink(identityID))
            let removePassword = self.binding(passwordSession, tokens: tokens, action: .removePassword)
            let removePasskey = self.binding(passkeySession, tokens: tokens, action: .removePasskey(keyID))
            let unlinkProof = try await self.proof(store, userID, unlink)
            let passkey = AccountCredentialSource.passkey(id: keyID, relyingPartyID: key.relyingPartyID,
                revision: AccountActionProofStore.passkeyRevision(key, tokens: tokens))
            let social = AccountCredentialSource.social(id: identityID, provider: .github,
                revision: AccountActionProofStore.socialRevision(identity, tokens: tokens), configurationRevision: configurationRevision)
            let passwordProof = try await app.db.transaction { tx in
                try await store.issueVerified(source: passkey, userID: userID, binding: removePassword, verifiedAt: Date(), on: tx)
            }
            let passkeyProof = try await app.db.transaction { tx in
                try await store.issueVerified(source: social, userID: userID, binding: removePasskey, verifiedAt: Date(), on: tx)
            }

            let complete: @Sendable (AccountActionBinding, String) async throws -> Bool = { binding, proof in
                do {
                    let result = try await store.withProof(token: proof, userID: userID, binding: binding, newSessionHash: tokens.generate().hash) { current, tx in
                        switch binding.action {
                        case .unlink(let id):
                            let target = try await SocialIdentity.find(id, on: tx)
                            try await XCTUnwrap(target).delete(on: tx)
                        case .removePassword:
                            current.passwordHash = nil
                            try await current.update(on: tx)
                        case .removePasskey(let id):
                            let target = try await UserPasskey.find(id, on: tx)
                            try await XCTUnwrap(target).delete(on: tx)
                        default:
                            throw Abort(.internalServerError)
                        }
                        return true
                    }
                    return result.value
                } catch AccountActionProofStore.Failure.invalidProof {
                    return false
                }
            }
            async let didUnlink = complete(unlink, unlinkProof)
            async let didRemovePassword = complete(removePassword, passwordProof)
            async let didRemovePasskey = complete(removePasskey, passkeyProof)
            let outcomes = try await [didUnlink, didRemovePassword, didRemovePasskey]
            XCTAssertEqual(outcomes.filter(\.self).count, 1)
            let hasPassword = try await User.find(userID, on: app.db)?.passwordHash != nil
            let hasPasskey = try await UserPasskey.find(keyID, on: app.db) != nil
            let hasSocial = try await SocialIdentity.find(identityID, on: app.db) != nil
            XCTAssertEqual([hasSocial, hasPassword, hasPasskey], outcomes.map { !$0 })
            let sessions = try await Session.query(on: app.db).filter(\.$user.$id == userID).count()
            let proofs = try await AuthenticationChallenge.query(on: app.db).filter(\.$user.$id == userID).count()
            XCTAssertEqual(sessions, 1)
            XCTAssertEqual(proofs, 0)
        }
    }

    private enum Injected: Error { case audit }
    private struct RejectCredentialAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on database: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: database)
            if model.action == "account.identity.unlinked" { throw Injected.audit }
        }
    }
    func testAuditAndSessionCreationFailuresRollBackMutationProofAndSessionRotation() async throws {
        for failAudit in [true, false] {
            try await withDB { app, tokens, user, session in
                let userID = try user.requireID(), store = self.store(app, tokens)
                let identity = SocialIdentity(provider: .github, subject: "123", userID: userID)
                try await identity.create(on: app.db)
                let id = try identity.requireID(), binding = self.binding(session, tokens: tokens, action: .unlink(id))
                let token = try await self.proof(store, userID, binding), replacement = tokens.generate()
                if failAudit { app.databases.middleware.use(RejectCredentialAudit(), on: .psql) }
                else {
                    let other = User(email: "other-proof@example.com", name: "Other")
                    try await other.create(on: app.db)
                    try await Session(userID: other.requireID(), tokenHash: replacement.hash, expiresAt: Date().addingTimeInterval(3600)).create(on: app.db)
                }
                // Fluent snapshots middleware in each Database context; construct the tested store after injection.
                let testedStore = self.store(app, tokens)
                do {
                    _ = try await testedStore.withProof(token: token, userID: userID, binding: binding, newSessionHash: replacement.hash) { _, tx in
                        guard let row = try await SocialIdentity.find(id, on: tx) else { throw Abort(.notFound) }
                        try await row.delete(on: tx); return id
                    }
                    XCTFail("Injected failure committed")
                } catch {
                    if failAudit { XCTAssertTrue(error is Injected) }
                    else { XCTAssertEqual(error as? SessionStoreError, .hashCollision) }
                }
                let saved = try await SocialIdentity.find(id, on: app.db)
                XCTAssertNotNil(saved)
                let proof = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(token)).count()
                let original = try await Session.query(on: app.db).filter(\.$tokenHash == session).count()
                let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "account.identity.unlinked").count()
                let denials = try await AuditEvent.query(on: app.db).filter(\.$action == "account.credential.change.failed").count()
                XCTAssertEqual(proof, 1); XCTAssertEqual(original, 1); XCTAssertEqual(audits, 0)
                XCTAssertEqual(denials, 1)
            }
        }
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date
        init(_ value: Date) { self.value = value }
        func now() -> Date { lock.lock(); defer { lock.unlock() }; return value }
        func advance(_ seconds: TimeInterval = 400) { lock.lock(); defer { lock.unlock() }; value = value.addingTimeInterval(seconds) }
    }
    func testProofExpiringDuringMutationCannotCommit() async throws {
        try await withDB { app, tokens, user, session in
            let userID = try user.requireID(), store = self.store(app, tokens)
            let binding = self.binding(session, tokens: tokens, action: .setPassword), token = try await self.proof(store, userID, binding)
            let clock = Clock(Date()), original = user.passwordHash
            let hash = try await BcryptPasswordHasher(cost: 4).hash("next-account-password")
            do {
                _ = try await store.withProof(token: token, userID: userID, binding: binding,
                    newSessionHash: tokens.generate().hash, clock: { clock.now() }) { current, tx in
                    current.passwordHash = hash; try await current.update(on: tx); clock.advance(); return true
                }
                XCTFail("Expired proof committed")
            } catch { XCTAssertEqual(error as? AccountActionProofStore.Failure, .invalidProof) }
            let saved = try await User.find(userID, on: app.db)
            XCTAssertEqual(saved?.passwordHash, original)
            let retained = try await Session.query(on: app.db).filter(\.$tokenHash == session).count()
            XCTAssertEqual(retained, 1)
        }
    }

    func testSessionExpiringBeforeProofCannotBeRotatedByMutation() async throws {
        try await withDB { app, tokens, user, session in
            let userID = try user.requireID(), store = self.store(app, tokens), now = Date()
            let row = try await Session.query(on: app.db).filter(\.$tokenHash == session).first()
            let currentSession = try XCTUnwrap(row)
            currentSession.expiresAt = now.addingTimeInterval(50)
            try await currentSession.update(on: app.db)
            let binding = self.binding(session, tokens: tokens, action: .setPassword), token = try await self.proof(store, userID, binding)
            let clock = Clock(Date()), original = user.passwordHash, rotated = tokens.generate()
            let hash = try await BcryptPasswordHasher(cost: 4).hash("next-account-password")
            do {
                _ = try await store.withProof(token: token, userID: userID, binding: binding,
                    newSessionHash: rotated.hash, clock: { clock.now() }) { current, tx in
                    current.passwordHash = hash; try await current.update(on: tx); clock.advance(100); return true
                }
                XCTFail("Expired session committed despite an unexpired action proof")
            } catch { XCTAssertEqual(error as? AccountActionProofStore.Failure, .invalidProof) }
            let saved = try await User.find(userID, on: app.db)
            XCTAssertEqual(saved?.passwordHash, original)
            let newSessions = try await Session.query(on: app.db).filter(\.$tokenHash == rotated.hash).count()
            XCTAssertEqual(newSessions, 0)
        }
    }

    private struct ExpireAfterCredentialAudit: AsyncModelMiddleware {
        let clock: Clock
        let elapsed: TimeInterval
        func create(model: AuditEvent, on database: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: database)
            if model.action == "account.identity.unlinked" { clock.advance(elapsed) }
        }
    }

    func testProofAndSessionExpiryAfterCredentialAuditCannotCommit() async throws {
        for shortSession in [false, true] {
            try await withDB { app, tokens, user, session in
                let userID = try user.requireID(), store = self.store(app, tokens)
                if shortSession {
                    let saved = try await Session.query(on: app.db).filter(\.$tokenHash == session).first()
                    let row = try XCTUnwrap(saved); row.expiresAt = Date().addingTimeInterval(50)
                    try await row.update(on: app.db)
                }
                let identity = SocialIdentity(provider: .github, subject: "123", userID: userID)
                try await identity.create(on: app.db)
                let id = try identity.requireID(), binding = self.binding(session, tokens: tokens, action: .unlink(id))
                let token = try await self.proof(store, userID, binding), rotated = tokens.generate(), clock = Clock(Date())
                app.databases.middleware.use(ExpireAfterCredentialAudit(clock: clock, elapsed: shortSession ? 100 : 400), on: .psql)
                let tested = self.store(app, tokens)
                do {
                    _ = try await tested.withProof(token: token, userID: userID, binding: binding,
                        newSessionHash: rotated.hash, clock: { clock.now() }) { _, tx in
                        guard let row = try await SocialIdentity.find(id, on: tx) else { throw Abort(.notFound) }
                        try await row.delete(on: tx); return true
                    }
                    XCTFail("Expired authority committed after the credential success audit")
                } catch { XCTAssertEqual(error as? AccountActionProofStore.Failure, .invalidProof) }
                let retained = try await SocialIdentity.find(id, on: app.db)
                XCTAssertNotNil(retained)
                let proof = try await AuthenticationChallenge.query(on: app.db).filter(\.$tokenHash == tokens.hash(token)).first()
                XCTAssertNotNil(proof)
                let replacement = try await Session.query(on: app.db).filter(\.$tokenHash == rotated.hash).count()
                XCTAssertEqual(replacement, 0)
                let successes = try await AuditEvent.query(on: app.db).filter(\.$action == "account.identity.unlinked").count()
                XCTAssertEqual(successes, 0)
            }
        }
    }
}
