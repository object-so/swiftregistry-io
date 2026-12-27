import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentTokenStore``의 **Postgres 통합** 테스트. 해시만 저장·조직 스코프·멱등 폐기·교차 조직 격리, 그리고
/// **발급→인증→폐기→인증실패** 수용 기준(#48)을 실 DB로 검증한다. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1`
/// + `DATABASE_URL`이 없으면 XCTSkip.
final class FluentTokenStoreTests: XCTestCase {
    private static let pepper = "test-token-hash-pepper"
    private static func hasher() throws -> TokenHasher { try TokenHasher(pepper: pepper) }

    private func withDB(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — Postgres 통합 테스트 건너뜀.")
        }
        guard let dbURL = ProcessInfo.processInfo.environment["DATABASE_URL"], !dbURL.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — Postgres 통합 테스트 건너뜀.")
        }
        let app = try await Application.make(.testing)
        // canonical 스코프(package:*) 토큰을 만들면 `WidenTokenScopeCheck.revert`(좁은 CHECK 재추가)가 23514로
        // 실패해 스키마를 더럽힌다(narrowing 되돌림의 정상 동작). revert 전에 tokens를 비워 자가 격리한다.
        func cleanRevert() async {
            try? await Token.query(on: app.db).delete()
            try? await app.autoRevert()
        }
        do {
            // Lock holders, competing transactions and observers need independent connections.
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL), maxConnectionsPerEventLoop: 4), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            // 비파괴적 정리: 다른 표준 하니스와 동일하게 시작 시 revert(토큰 먼저 비워 narrowing-revert 실패 회피).
            // `DROP SCHEMA`는 DATABASE_URL이 공유/개발 DB를 가리키면 전체 스키마를 날릴 수 있어 쓰지 않는다.
            await cleanRevert()
            try await app.autoMigrate()
            try await body(app)
        } catch {
            await cleanRevert(); try? await app.asyncShutdown(); throw error
        }
        await cleanRevert()
        try await app.asyncShutdown()
    }

    private func seedOrg(_ app: Application, slug: String) async throws -> UUID {
        let org = try Organization(name: slug, slug: slug)
        try await org.create(on: app.db)
        return try org.requireID()
    }

    private func seedIssuer(_ app: Application, org: UUID, label: String? = "issuer") async throws -> PublishIdentity {
        let token = try Token(organizationID: org, name: "fixture-issuer",
                              tokenHash: Self.hasher().hash(UUID().uuidString), scopes: [.admin])
        try await token.create(on: app.db)
        return PublishIdentity(tokenID: try token.requireID(), organizationID: org, actorLabel: label, scopes: [.admin])
    }

    private enum AuditInsertFailure: Error, Equatable { case injected }

    private struct RejectAuditInsert: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: db)
            throw AuditInsertFailure.injected
        }
    }

    func testBearerTokenChangesPersistRequiredAuditEvents() async throws {
        try await withDB { app in
            let org = try await self.seedOrg(app, slug: "acme")
            let store = FluentTokenStore(database: app.db, identity: try await self.seedIssuer(app, org: org), clientIP: "203.0.113.9")
            let hash = try Self.hasher().hash("audit-fixture-token")
            let summary = try await store.create(NewTokenRecord(organizationID: org, name: "ci",
                tokenHash: hash, scopes: [.packageRead], expiresAt: nil))
            try await store.revoke(id: summary.id, organizationID: org)
            try await store.revoke(id: summary.id, organizationID: org)
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 2)
            XCTAssertTrue(events.allSatisfy { $0.outcome == .success })
            XCTAssertEqual(Set(events.map(\.action)), ["token.issued", "token.revoked"])
            for event in events {
                XCTAssertEqual(event.$organization.id, org)
                XCTAssertEqual(event.organizationLabel, "acme")
                XCTAssertEqual(event.actorLabel, "issuer")
                XCTAssertEqual(event.subject, summary.id.uuidString)
                XCTAssertEqual(event.ip, "203.0.113.9")
                XCTAssertNotNil(event.createdAt)
                XCTAssertFalse(event.detail?.contains(hash) == true)
                XCTAssertEqual(event.detail, event.action == "token.issued" ? "scopes=package:read" : nil)
            }
        }
    }

    func testBearerTokenChangesRollBackWhenAuditInsertFails() async throws {
        for issuing in [true, false] {
            try await withDB { app in
                let org = try await self.seedOrg(app, slug: "acme")
                let token = try Token(organizationID: org, name: "ci", tokenHash: Self.hasher().hash("audit-failure"),
                                      scopes: [.packageRead], expiresAt: nil)
                if !issuing { try await token.create(on: app.db) }
                let issuer = try await self.seedIssuer(app, org: org)
                app.databases.middleware.use(RejectAuditInsert(), on: .psql)
                let store = FluentTokenStore(database: app.db, identity: issuer, clientIP: "203.0.113.9")
                do {
                    if issuing {
                        _ = try await store.create(NewTokenRecord(organizationID: org, name: "ci",
                            tokenHash: token.tokenHash, scopes: [.packageRead], expiresAt: nil))
                    } else { try await store.revoke(id: token.requireID(), organizationID: org) }
                    XCTFail("Bearer token change must fail when its required audit insert fails")
                } catch { XCTAssertEqual(error as? AuditInsertFailure, .injected) }
                let tokens = try await Token.query(on: app.db).filter(\.$id != XCTUnwrap(issuer.tokenID)).all()
                if issuing { XCTAssertTrue(tokens.isEmpty) }
                else {
                    XCTAssertEqual(tokens.count, 1)
                    XCTAssertNil(tokens.first?.revokedAt)
                }
                let auditCount = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(auditCount, 0)
            }
        }
    }

    func testMissingOrCrossTenantAuditIdentityCannotMutateTokens() async throws {
        try await withDB { app in
            let org = try await self.seedOrg(app, slug: "acme")
            let other = try await self.seedOrg(app, slug: "other")
            let token = try Token(organizationID: org, name: "ci", tokenHash: Self.hasher().hash("identity-check"),
                                  scopes: [.packageRead], expiresAt: nil)
            try await token.create(on: app.db)
            let contexts: [PublishIdentity?] = [nil, .init(organizationID: other, actorLabel: "foreign", scopes: [.orgAdmin])]
            for identity in contexts {
                let store = FluentTokenStore(database: app.db, identity: identity)
                await XCTAssertThrowsErrorAsync(try await store.create(NewTokenRecord(organizationID: org, name: "new",
                    tokenHash: Self.hasher().hash("new-token"), scopes: [.packageRead], expiresAt: nil))) { error in
                    XCTAssertEqual(error as? TokenStoreError, .organizationRequired)
                }
                await XCTAssertThrowsErrorAsync(try await store.revoke(id: token.requireID(), organizationID: org)) { error in
                    XCTAssertEqual(error as? TokenStoreError, .notFound)
                }
            }
            let tokens = try await Token.query(on: app.db).all()
            XCTAssertEqual(tokens.count, 1)
            XCTAssertNil(tokens.first?.revokedAt)
            let events = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(events, 0)
        }
    }

    func testBearerAuditActorFallbacksRemainIdentifiable() async throws {
        try await withDB { app in
            let org = try await self.seedOrg(app, slug: "acme")
            let blank = try await self.seedIssuer(app, org: org, label: " ")
            let absent = try await self.seedIssuer(app, org: org, label: nil)
            let contexts = [blank, absent]
            for (index, identity) in contexts.enumerated() {
                let store = FluentTokenStore(database: app.db, identity: identity)
                let summary = try await store.create(NewTokenRecord(organizationID: org, name: "ci",
                    tokenHash: Self.hasher().hash("fallback-\(index)"), scopes: [.packageRead], expiresAt: nil))
                let event = try await AuditEvent.query(on: app.db).filter(\.$subject == summary.id.uuidString).first()
                XCTAssertEqual(event?.actorLabel, try XCTUnwrap(identity.tokenID).uuidString)
                XCTAssertEqual(event?.$organization.id, org)
            }
            let target = try await self.seedIssuer(app, org: org, label: "target")
            let revoked = try XCTUnwrap(target.tokenID)
            let unlabeled = PublishIdentity(organizationID: org, scopes: [.orgAdmin])
            try await FluentTokenStore(database: app.db, identity: unlabeled).revoke(id: revoked, organizationID: org)
            let event = try await AuditEvent.query(on: app.db).filter(\.$subject == revoked.uuidString)
                .filter(\.$action == "token.revoked").first()
            XCTAssertEqual(event?.actorLabel, "bearer-token")
        }
    }

    func testTokenStateLockRequiresTransaction() async throws {
        try await withDB { app in
            await XCTAssertThrowsErrorAsync(try await FluentTokenStore.lockedToken(id: UUID(), organizationID: UUID(), on: app.db)) { error in
                XCTAssertEqual(error as? TokenStoreConfigurationError, .transactionalSQLRequired)
            }
        }
    }

    private static func waitForTwoTokenLockWaiters(on db: any Database) async throws -> Bool {
        let sql = db as! any SQLDatabase
        struct Count: Decodable { let count: Int }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            // Queue advisory precedes the token row lock, so the second revoker can wait at either lock.
            let row = try await sql.raw("""
                SELECT count(*) AS count FROM pg_stat_activity
                WHERE datname = current_database() AND pid <> pg_backend_pid()
                  AND wait_event_type = 'Lock'
                  AND ((wait_event = 'advisory' AND query LIKE '%publish-queue%')
                    OR (wait_event IN ('tuple', 'transactionid') AND query LIKE '%tokens%'))
                """).first(decoding: Count.self)
            if row?.count == 2 { return true }
            await Task.yield()
        }
        return false
    }

    func testConcurrentSessionAndBearerRevocationsRecordOneStateChange() async throws {
        try await withDB { app in
            let org = try await self.seedOrg(app, slug: "acme")
            let owner = User(email: "owner@example.com", name: "Owner")
            try await owner.create(on: app.db)
            let ownerID = try owner.requireID()
            try await Membership(userID: ownerID, organizationID: org, role: .owner).create(on: app.db)
            let bearer = FluentTokenStore(database: app.db, identity: try await self.seedIssuer(app, org: org))
            let session = FluentOrgStore(database: app.db)
            let token = try await bearer.create(NewTokenRecord(organizationID: org, name: "ci",
                tokenHash: Self.hasher().hash("concurrent-revoke"), scopes: [.packageRead], expiresAt: nil))
            let (bearerTask, sessionTask, bothWaiting) = try await app.db.transaction { holder in
                let sql = holder as! any SQLDatabase
                try await sql.raw("SELECT id FROM tokens WHERE id = \(bind: token.id) FOR UPDATE").run()
                let bearerTask = Task {
                    do { try await bearer.revoke(id: token.id, organizationID: org); return "ok" }
                    catch { return "unexpected:\(String(reflecting: error))" }
                }
                let sessionTask = Task {
                    do { try await session.revokeTokenAsOwner(org: org, caller: ownerID, tokenID: token.id); return "ok" }
                    catch { return "unexpected:\(String(reflecting: error))" }
                }
                let waiting: Bool
                do { waiting = try await Self.waitForTwoTokenLockWaiters(on: app.db) }
                catch { waiting = false }
                // Returning releases the real row lock before either task is awaited.
                return (bearerTask, sessionTask, waiting)
            }
            let results = await [bearerTask.value, sessionTask.value]
            XCTAssertTrue(bothWaiting, "Both revokers must reach PostgreSQL lock wait before release")
            XCTAssertEqual(results, ["ok", "ok"])
            let events = try await AuditEvent.query(on: app.db).filter(\.$action == "token.revoked").all()
            XCTAssertEqual(events.count, 1, "Concurrent paths must record exactly one effective revocation")
            let saved = try await Token.find(token.id, on: app.db)
            XCTAssertNotNil(saved?.revokedAt)
        }
    }

    func testCreatePersistsHashOnlyWithScopes() async throws {
        try await withDB { app in
            let orgID = try await self.seedOrg(app, slug: "acme")
            let store = FluentTokenStore(database: app.db, identity: try await self.seedIssuer(app, org: orgID))
            let hash = try Self.hasher().hash("plaintext-value")
            let summary = try await store.create(NewTokenRecord(
                organizationID: orgID, name: "ci", tokenHash: hash,
                scopes: [.packagePublish, .packageRead], expiresAt: nil))
            XCTAssertEqual(summary.scopes, [.packagePublish, .packageRead])

            // DB 행은 해시만 보관한다(소문자 64 hex). 평문 컬럼은 모델에 존재하지 않는다.
            let row = try await Token.find(summary.id, on: app.db)
            XCTAssertEqual(row?.tokenHash, hash)
            XCTAssertEqual(row?.tokenHash.count, 64)
            XCTAssertNil(row?.revokedAt)
        }
    }

    func testListIsOrgScopedNewestFirst() async throws {
        try await withDB { app in
            let acme = try await self.seedOrg(app, slug: "acme")
            let other = try await self.seedOrg(app, slug: "other")
            let issuer = try await self.seedIssuer(app, org: acme)
            let store = FluentTokenStore(database: app.db, identity: issuer)
            _ = try await store.create(NewTokenRecord(organizationID: acme, name: "first",
                tokenHash: try Self.hasher().hash("a"), scopes: [.packageRead], expiresAt: nil))
            _ = try await store.create(NewTokenRecord(organizationID: acme, name: "second",
                tokenHash: try Self.hasher().hash("b"), scopes: [.packageRead], expiresAt: nil))
            let otherStore = FluentTokenStore(database: app.db, identity: try await self.seedIssuer(app, org: other))
            _ = try await otherStore.create(NewTokenRecord(organizationID: other, name: "foreign",
                tokenHash: try Self.hasher().hash("c"), scopes: [.packageRead], expiresAt: nil))

            let list = try await store.list(organizationID: acme)
            XCTAssertEqual(list.count, 3, "실제 부모 1개와 발급 자식 2개이며 타 조직 토큰은 제외")
            XCTAssertEqual(list.map(\.name), ["second", "first", "fixture-issuer"], "created_at 내림차순")
        }
    }

    func testRevokeIsIdempotentAndCrossOrgIsolated() async throws {
        try await withDB { app in
            let acme = try await self.seedOrg(app, slug: "acme")
            let other = try await self.seedOrg(app, slug: "other")
            let store = FluentTokenStore(database: app.db, identity: try await self.seedIssuer(app, org: acme))
            let summary = try await store.create(NewTokenRecord(organizationID: acme, name: "ci",
                tokenHash: try Self.hasher().hash("a"), scopes: [.packageRead], expiresAt: nil))

            // 폐기 → revoked_at 설정.
            try await store.revoke(id: summary.id, organizationID: acme)
            let revoked1 = try await Token.find(summary.id, on: app.db)?.revokedAt
            XCTAssertNotNil(revoked1)

            // 멱등: 재폐기해도 timestamp 보존.
            try await store.revoke(id: summary.id, organizationID: acme)
            let revoked2 = try await Token.find(summary.id, on: app.db)?.revokedAt
            XCTAssertEqual(revoked1, revoked2)

            // 교차 조직: 타 조직으로 폐기 시도 → notFound, 행 불변.
            await XCTAssertThrowsErrorAsync(try await store.revoke(id: summary.id, organizationID: other)) { error in
                XCTAssertEqual(error as? TokenStoreError, .notFound)
            }
        }
    }

    /// #48 수용 기준: 발급한 토큰으로 인증 성공 → 폐기 → 재인증 실패.
    func testEndToEndIssueAuthenticateRevoke() async throws {
        try await withDB { app in
            let orgID = try await self.seedOrg(app, slug: "acme")
            let store = FluentTokenStore(database: app.db, identity: try await self.seedIssuer(app, org: orgID))
            let generated = try Self.hasher().generate()   // (plaintext, hash)
            let summary = try await store.create(NewTokenRecord(organizationID: orgID, name: "ci",
                tokenHash: generated.hash, scopes: [.packagePublish], expiresAt: nil))

            // 같은 pepper의 인증기로 평문 인증 → 성공(조직 귀속).
            let authenticator = PublishTokenAuthenticator(db: app.db, hasher: try Self.hasher(), envToken: nil)
            let identity = try await authenticator.authenticate(bearer: generated.plaintext, clientIP: nil)
            XCTAssertEqual(identity.organizationID, orgID)
            XCTAssertEqual(identity.tokenID, summary.id)

            // 폐기 후 재인증 → 거부.
            try await store.revoke(id: summary.id, organizationID: orgID)
            await XCTAssertThrowsErrorAsync(try await authenticator.authenticate(bearer: generated.plaintext, clientIP: nil)) { error in
                XCTAssertTrue(error is AuthError, "폐기된 토큰은 인증 거부")
            }
        }
    }
}
