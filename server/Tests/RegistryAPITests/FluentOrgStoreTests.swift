import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentOrgStore``의 **Postgres 통합** 테스트. 트랜잭션 원자성·owner 인가(권위적 DB 읽기)·마지막 owner 보호·
/// cross-tenant 격리, 그리고 **동시 강등 경합**(FOR UPDATE 직렬화)을 실 DB로 검증한다. CI엔 DB가 없으므로 게이트
/// 미충족 시 XCTSkip.
class OrgStoreDBTestCase: XCTestCase {
    func withDB(_ body: (Application) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — Postgres 통합 테스트 건너뜀.")
        }
        guard let dbURL = ProcessInfo.processInfo.environment["DATABASE_URL"], !dbURL.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — Postgres 통합 테스트 건너뜀.")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()
            try await app.autoMigrate()
            try await body(app)
        } catch {
            try? await app.autoRevert(); try? await app.asyncShutdown(); throw error
        }
        try? await app.autoRevert()
        try await app.asyncShutdown()
    }

    @discardableResult
    func seedUser(_ app: Application, _ email: String) async throws -> UUID {
        let user = User(email: email, name: email)
        try await user.create(on: app.db)
        return try user.requireID()
    }

    /// org + 주어진 owner 멤버십들을 직접 만든다(스토어 우회 — 시나리오 셋업용).
    func seedOrg(_ app: Application, slug: String, owners: [UUID], members: [UUID] = []) async throws -> UUID {
        let org = try Organization(name: slug, slug: slug)
        try await org.create(on: app.db)
        let orgID = try org.requireID()
        for owner in owners { try await Membership(userID: owner, organizationID: orgID, role: .owner).create(on: app.db) }
        for member in members { try await Membership(userID: member, organizationID: orgID, role: .member).create(on: app.db) }
        return orgID
    }

    /// 감사 이벤트를 org에 직접 심는다(라벨-with-FK 불변식 충족). createdAt은 @Timestamp(on: .create)로 자동 설정.
    func seedAudit(_ app: Application, org: UUID, slug: String, action: String, subject: String) async throws {
        try await AuditEvent(organizationID: org, organizationLabel: slug, action: action, subject: subject, outcome: .success).create(on: app.db)
    }

    func dummyHash(_ seed: String) -> String {
        try! TokenHasher(pepper: "test-pepper").hash(seed)
    }
}

final class FluentOrgStoreTests: OrgStoreDBTestCase {
    private func ownerCount(_ app: Application, _ org: UUID) async throws -> Int {
        try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$role == .owner).count()
    }

    private enum AuditInsertFailure: Error, Equatable { case injected }

    private struct RejectAuditInsert: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: db)
            throw AuditInsertFailure.injected
        }
    }

    func testMembershipChangesPersistAuditEventsInTheSameTransaction() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let target = try await self.seedUser(app, "member@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db, clientIP: "203.0.113.9")
            _ = try await store.addMember(org: org, caller: owner, targetUserID: target, role: .member)
            _ = try await store.changeRole(org: org, caller: owner, targetUserID: target, newRole: .admin)
            _ = try await store.changeRole(org: org, caller: owner, targetUserID: target, newRole: .admin)
            try await store.removeMember(org: org, caller: owner, targetUserID: target)

            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertTrue(events.allSatisfy { $0.outcome == .success })
            XCTAssertEqual(Set(events.map(\.action)), ["org.member.added", "org.member.role_changed", "org.member.removed"])
            XCTAssertEqual(events.count, 3, "A no-op role change must not add an event")
            for event in events {
                XCTAssertEqual(event.$organization.id, org)
                XCTAssertEqual(event.organizationLabel, "acme")
                XCTAssertEqual(event.$actor.id, owner)
                XCTAssertEqual(event.actorLabel, "owner@example.com")
                XCTAssertEqual(event.ip, "203.0.113.9")
                XCTAssertEqual(event.subject, target.uuidString)
                XCTAssertNotNil(event.createdAt)
                if event.action == "org.member.added" { XCTAssertEqual(event.detail, "role=member") }
                if event.action == "org.member.role_changed" { XCTAssertEqual(event.detail, "role=admin") }
            }
        }
    }

    func testMembershipChangesRollBackWhenAuditInsertFails() async throws {
        for operation in ["add", "role", "remove"] {
            try await withDB { app in
                let owner = try await self.seedUser(app, "owner@example.com")
                let target = try await self.seedUser(app, "member@example.com")
                let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: operation == "add" ? [] : [target])
                app.databases.middleware.use(RejectAuditInsert(), on: .psql)
                let store = FluentOrgStore(database: app.db)
                do {
                    switch operation {
                    case "add": _ = try await store.addMember(org: org, caller: owner, targetUserID: target, role: .member)
                    case "role": _ = try await store.changeRole(org: org, caller: owner, targetUserID: target, newRole: .admin)
                    default: try await store.removeMember(org: org, caller: owner, targetUserID: target)
                    }
                    XCTFail("\(operation) must fail when its audit insert fails")
                } catch { XCTAssertEqual(error as? AuditInsertFailure, .injected) }
                let membership = try await Membership.query(on: app.db)
                    .filter(\.$organization.$id == org).filter(\.$user.$id == target).first()
                if operation == "add" { XCTAssertNil(membership) }
                else { XCTAssertEqual(membership?.role, .member) }
                let count = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(count, 0, "The inserted event must roll back with the permission change")
            }
        }
    }

    func testSessionIssuedPlaintextAppearsOnlyInIssueFieldAndNeverInPersistence() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "session-fields", owners: [owner])
            let hasher = try TokenHasher(pepper: "session-field-coverage-fixture")
            let session = hasher.generate()
            _ = try await FluentSessionStore(database: app.db).create(.init(userID: owner, tokenHash: session.hash,
                expiresAt: Date().addingTimeInterval(3600)))
            app.tokenHasher = hasher
            configureSessionStore(app)
            configureOrgStore(app)
            RegistryRouting.installProblemRenderer(app)
            try app.register(collection: OrgController())
            do {
                var plaintext: String?
                var tokenID: UUID?
                try await app.test(.POST, "api/orgs/\(org)/tokens", beforeRequest: { req in
                    req.headers.add(name: .cookie, value: "\(SessionCookie.name)=\(session.plaintext)")
                    req.addCSRF(hasher: hasher)
                    try req.content.encode(CreateOrgTokenRequest(name: "field-coverage", scopes: ["package:read"], expiresAt: nil))
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .created)
                    var metadata = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any])
                    let issued = try XCTUnwrap(metadata.removeValue(forKey: "token") as? String)
                    XCTAssertTrue(issued.hasPrefix("swr_"))
                    XCTAssertEqual(res.body.string.components(separatedBy: issued).count - 1, 1,
                                   "The known plaintext must occur only once in the issuance response")
                    let otherFields = String(decoding: try JSONSerialization.data(withJSONObject: metadata), as: UTF8.self)
                    XCTAssertFalse(otherFields.contains(issued), "Issuance metadata must not contain the known plaintext")
                    XCTAssertFalse(otherFields.contains(hasher.hash(issued)), "Issuance metadata must not contain the stored hash")
                    plaintext = issued
                    tokenID = try XCTUnwrap(UUID(uuidString: XCTUnwrap(metadata["id"] as? String)))
                })
                let issued = try XCTUnwrap(plaintext)
                let id = try XCTUnwrap(tokenID)
                let hash = hasher.hash(issued)
                let stored = try await Token.find(id, on: app.db)
                XCTAssertTrue(stored?.tokenHash == hash, "The row must store the expected peppered hash")
                for revoked in [false, true] {
                    if revoked {
                        try await app.test(.DELETE, "api/orgs/\(org)/tokens/\(id)", beforeRequest: { req in
                            req.headers.add(name: .cookie, value: "\(SessionCookie.name)=\(session.plaintext)")
                            req.addCSRF(hasher: hasher)
                        }, afterResponse: { res async in
                            XCTAssertEqual(res.status, .noContent)
                            XCTAssertFalse(res.body.string.contains(issued), "Revocation response must not repeat plaintext")
                        })
                    }
                    try await app.test(.GET, "api/orgs/\(org)/tokens", beforeRequest: { req in
                        req.headers.add(name: .cookie, value: "\(SessionCookie.name)=\(session.plaintext)")
                    }, afterResponse: { res async in
                        XCTAssertEqual(res.status, .ok)
                        if !revoked { XCTAssertTrue(res.body.string.lowercased().contains(id.uuidString.lowercased())) }
                        XCTAssertFalse(res.body.string.contains(issued), "Listing metadata must not repeat plaintext")
                        XCTAssertFalse(res.body.string.contains(hash), "Listing metadata must not expose the stored hash")
                    })
                }
                let revokedRow = try await Token.find(id, on: app.db)
                XCTAssertNotNil(revokedRow?.revokedAt)
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                let tokenLeaks = try await sql.raw("SELECT count(*) AS leaks FROM tokens t WHERE strpos(to_jsonb(t)::text, \(bind: issued)) > 0").first()
                let auditLeaks = try await sql.raw("SELECT count(*) AS leaks FROM audit_events a WHERE strpos(to_jsonb(a)::text, \(bind: issued)) > 0").first()
                let auditHashLeaks = try await sql.raw("SELECT count(*) AS leaks FROM audit_events a WHERE strpos(to_jsonb(a)::text, \(bind: hash)) > 0").first()
                XCTAssertEqual(try XCTUnwrap(tokenLeaks).decode(column: "leaks", as: Int.self), 0, "No token column may store plaintext")
                XCTAssertEqual(try XCTUnwrap(auditLeaks).decode(column: "leaks", as: Int.self), 0, "No audit column may store plaintext")
                XCTAssertEqual(try XCTUnwrap(auditHashLeaks).decode(column: "leaks", as: Int.self), 0, "No audit column may store the token hash")
                let events = try await AuditEvent.query(on: app.db).all()
                XCTAssertTrue(events.allSatisfy { $0.outcome == .success })
                XCTAssertEqual(Set(events.map(\.action)), ["token.issued", "token.revoked"])
                XCTAssertEqual(events.count, 2)
            } catch {
                try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
                throw error
            }
            // The unique fixture organization bounds cleanup even before a response ID is available.
            try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
        }
    }

    func testSessionTokenChangesPersistAuditEventsInTheirTransaction() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db, clientIP: "203.0.113.9")
            let hash = self.dummyHash("session-audit")
            let token = try await store.createTokenAsOwner(org: org, caller: owner, name: "bootstrap",
                                                          tokenHash: hash, scopes: [.packageRead], expiresAt: nil)
            try await store.revokeTokenAsOwner(org: org, caller: owner, tokenID: token.id)
            let firstRevoked = try await Token.find(token.id, on: app.db)
            XCTAssertNotNil(firstRevoked?.revokedAt)
            try await store.revokeTokenAsOwner(org: org, caller: owner, tokenID: token.id)
            let repeated = try await Token.find(token.id, on: app.db)
            XCTAssertEqual(repeated?.revokedAt, firstRevoked?.revokedAt)

            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 2, "Repeated revocation must not add a false state change")
            XCTAssertTrue(events.allSatisfy { $0.outcome == .success })
            XCTAssertEqual(Set(events.map(\.action)), ["token.issued", "token.revoked"])
            for event in events {
                XCTAssertEqual(event.$organization.id, org)
                XCTAssertEqual(event.organizationLabel, "acme")
                XCTAssertEqual(event.$actor.id, owner)
                XCTAssertEqual(event.actorLabel, "owner@example.com")
                XCTAssertEqual(event.ip, "203.0.113.9")
                XCTAssertEqual(event.subject, token.id.uuidString)
                XCTAssertNotNil(event.createdAt)
                XCTAssertFalse(event.detail?.contains(hash) == true)
                XCTAssertEqual(event.detail, event.action == "token.issued" ? "scopes=package:read,via=session" : "via=session")
            }
            try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
        }
    }

    func testSessionTokenChangesRollBackWhenAuditInsertFails() async throws {
        for issuing in [true, false] {
            try await withDB { app in
                let owner = try await self.seedUser(app, "owner@example.com")
                let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
                let token = try Token(organizationID: org, name: "bootstrap", tokenHash: self.dummyHash("rollback"),
                                      scopes: [.packageRead], expiresAt: nil)
                if !issuing { try await token.create(on: app.db) }
                app.databases.middleware.use(RejectAuditInsert(), on: .psql)
                let store = FluentOrgStore(database: app.db)
                do {
                    if issuing {
                        _ = try await store.createTokenAsOwner(org: org, caller: owner, name: "bootstrap",
                                                              tokenHash: token.tokenHash, scopes: [.packageRead], expiresAt: nil)
                    } else {
                        try await store.revokeTokenAsOwner(org: org, caller: owner, tokenID: token.requireID())
                    }
                    XCTFail("Token change must fail when its audit insert fails")
                } catch { XCTAssertEqual(error as? AuditInsertFailure, .injected) }
                let tokens = try await Token.query(on: app.db).all()
                if issuing { XCTAssertTrue(tokens.isEmpty) }
                else {
                    XCTAssertEqual(tokens.count, 1)
                    XCTAssertNil(tokens.first?.revokedAt)
                }
                let auditCount = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(auditCount, 0)
                try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
            }
        }
    }

    func testOrgCreationPersistsRequiredAuditWithScopeClaim() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let store = FluentOrgStore(database: app.db, clientIP: "203.0.113.9")
            let org = try await store.createOrg(name: "Acme", slug: "acme", ownerUserID: owner, claimScope: true)
            let events = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(events.count, 1)
            let event = events.first
            XCTAssertEqual(event?.action, "org.created")
            XCTAssertEqual(event?.outcome, .success)
            XCTAssertEqual(event?.subject, "acme")
            XCTAssertEqual(event?.$organization.id, org.id)
            XCTAssertEqual(event?.organizationLabel, "acme")
            XCTAssertEqual(event?.$actor.id, owner)
            XCTAssertEqual(event?.actorLabel, "owner@example.com")
            XCTAssertEqual(event?.ip, "203.0.113.9")
            XCTAssertNotNil(event?.createdAt)
            XCTAssertNil(event?.detail)
            XCTAssertEqual(org.claimedScope, "acme")
        }
    }

    func testOrgCreationRollsBackAllWritesWhenAuditInsertFails() async throws {
        for claimScope in [false, true] {
            try await withDB { app in
                let owner = try await self.seedUser(app, "owner@example.com")
                app.databases.middleware.use(RejectAuditInsert(), on: .psql)
                let store = FluentOrgStore(database: app.db)
                do {
                    _ = try await store.createOrg(name: "Acme", slug: "acme", ownerUserID: owner, claimScope: claimScope)
                    XCTFail("Organization creation must fail when its required audit insert fails")
                } catch { XCTAssertEqual(error as? AuditInsertFailure, .injected) }
                let orgs = try await Organization.query(on: app.db).filter(\.$slug == "acme").count()
                let memberships = try await Membership.query(on: app.db).filter(\.$user.$id == owner).count()
                let scopes = try await PackageScope.query(on: app.db).filter(\.$name == "acme").count()
                let events = try await AuditEvent.query(on: app.db).count()
                XCTAssertEqual(orgs, 0)
                XCTAssertEqual(memberships, 0)
                XCTAssertEqual(scopes, 0)
                XCTAssertEqual(events, 0)
                let users = try await User.query(on: app.db).count()
                XCTAssertEqual(users, 1, "Existing owner must survive the failed transaction")
            }
        }
    }

    // MARK: - createOrg

    func testCreateOrgAtomicallyMakesOrgAndOwnerMembership() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app, "owner@example.com")
            let store = FluentOrgStore(database: app.db)
            let summary = try await store.createOrg(name: "Acme", slug: "acme", ownerUserID: userID, claimScope: false)
            XCTAssertEqual(summary.role, .owner)
            let memberships = try await Membership.query(on: app.db).filter(\.$organization.$id == summary.id).all()
            XCTAssertEqual(memberships.count, 1)
            XCTAssertEqual(memberships.first?.role, .owner)
            XCTAssertEqual(memberships.first?.$user.id, userID)
        }
    }

    func testCreateOrgDuplicateSlugReturnsSlugTaken() async throws {
        try await withDB { app in
            let userID = try await self.seedUser(app, "u@example.com")
            let store = FluentOrgStore(database: app.db)
            _ = try await store.createOrg(name: "Acme", slug: "acme", ownerUserID: userID, claimScope: false)
            await XCTAssertThrowsErrorAsync(try await store.createOrg(name: "Acme2", slug: "acme", ownerUserID: userID, claimScope: false)) { error in
                XCTAssertEqual(error as? OrgStoreError, .slugTaken)
            }
        }
    }

    func testCreateOrgClaimScopeConflictRollsBack() async throws {
        try await withDB { app in
            let u1 = try await self.seedUser(app, "u1@example.com")
            let store = FluentOrgStore(database: app.db)

            // 다른 org가 이미 scope "taken"을 소유(예: Phase 3 publish가 만든, org slug와 무관한 scope).
            let other = try await self.seedOrg(app, slug: "other", owners: [u1])
            try await PackageScope(organizationID: other, scope: try Scope("taken")).create(on: app.db)

            // slug "taken"은 아직 org가 없어 비어 있으므로 org 생성은 통과하나, claimScope가 이미 점유된 scope
            // "taken"에서 막혀 **scopeTaken** + 전체 롤백된다(org/owner 멤버십 행이 남지 않아야 함).
            await XCTAssertThrowsErrorAsync(try await store.createOrg(name: "Taken", slug: "taken", ownerUserID: u1, claimScope: true)) { error in
                XCTAssertEqual(error as? OrgStoreError, .scopeTaken)
            }
            let orgCount = try await Organization.query(on: app.db).filter(\.$slug == "taken").count()
            XCTAssertEqual(orgCount, 0, "scope 충돌 시 org 행이 롤백된다(고아 없음)")
            let scopeCount = try await PackageScope.query(on: app.db).filter(\.$name == "taken").count()
            XCTAssertEqual(scopeCount, 1, "scope는 원 소유 org만")
        }
    }

    // MARK: - addMember

    func testAddMemberUnknownUserReturnsMemberNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.addMember(org: org, caller: owner, targetUserID: UUID(), role: .member)) { error in
                XCTAssertEqual(error as? OrgStoreError, .memberNotFound)
            }
        }
    }

    func testAddMemberDuplicateReturnsAlreadyMember() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let target = try await self.seedUser(app, "t@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [target])
            let store = FluentOrgStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.addMember(org: org, caller: owner, targetUserID: target, role: .member)) { error in
                XCTAssertEqual(error as? OrgStoreError, .alreadyMember)
            }
        }
    }

    func testAddMemberByNonOwnerReturnsNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let target = try await self.seedUser(app, "t@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            let store = FluentOrgStore(database: app.db)
            // member가 멤버를 추가하려 하면 owner 집합에 없으므로 notFound.
            await XCTAssertThrowsErrorAsync(try await store.addMember(org: org, caller: member, targetUserID: target, role: .member)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    // MARK: - last-owner 보호

    func testRemoveLastOwnerIsRejectedAndRowRemains() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.removeMember(org: org, caller: owner, targetUserID: owner)) { error in
                XCTAssertEqual(error as? OrgStoreError, .lastOwner)
            }
            let remaining = try await self.ownerCount(app, org)
            XCTAssertEqual(remaining, 1, "마지막 owner 행은 남는다")
        }
    }

    func testDemoteLastOwnerRejectedButTwoOwnersAllowsDemote() async throws {
        try await withDB { app in
            let a = try await self.seedUser(app, "a@example.com")
            let b = try await self.seedUser(app, "b@example.com")
            let store = FluentOrgStore(database: app.db)

            // 단독 owner 강등 → lastOwner.
            let solo = try await self.seedOrg(app, slug: "solo", owners: [a])
            await XCTAssertThrowsErrorAsync(try await store.changeRole(org: solo, caller: a, targetUserID: a, newRole: .member)) { error in
                XCTAssertEqual(error as? OrgStoreError, .lastOwner)
            }

            // owner 2명이면 한 명 강등 성공.
            let duo = try await self.seedOrg(app, slug: "duo", owners: [a, b])
            _ = try await store.changeRole(org: duo, caller: a, targetUserID: b, newRole: .member)
            let duoOwners = try await self.ownerCount(app, duo)
            XCTAssertEqual(duoOwners, 1)
        }
    }

    func testAddMemberByOwnerSucceedsAndPromotionToOwnerWorks() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let newcomer = try await self.seedUser(app, "n@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)

            // owner가 member로 추가.
            let added = try await store.addMember(org: org, caller: owner, targetUserID: newcomer, role: .member)
            XCTAssertEqual(added.role, .member)
            // member → owner 승격(owner 2명 됨).
            let promoted = try await store.changeRole(org: org, caller: owner, targetUserID: newcomer, newRole: .owner)
            XCTAssertEqual(promoted.member.role, .owner)
            XCTAssertTrue(promoted.changed, "역할 전이는 changed=true")
            let owners = try await self.ownerCount(app, org)
            XCTAssertEqual(owners, 2)
        }
    }

    func testAdminCallerCannotManageMembers() async throws {
        // admin은 멤버 관리 권한이 없다(owner 전용) — owner 집합에 없어 notFound.
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let adminUser = try await self.seedUser(app, "admin@example.com")
            let target = try await self.seedUser(app, "t@example.com")
            let org = try Organization(name: "acme", slug: "acme")
            try await org.create(on: app.db)
            let orgID = try org.requireID()
            try await Membership(userID: owner, organizationID: orgID, role: .owner).create(on: app.db)
            try await Membership(userID: adminUser, organizationID: orgID, role: .admin).create(on: app.db)
            try await Membership(userID: target, organizationID: orgID, role: .member).create(on: app.db)
            let store = FluentOrgStore(database: app.db)

            await XCTAssertThrowsErrorAsync(try await store.removeMember(org: orgID, caller: adminUser, targetUserID: target)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound, "admin은 owner가 아니므로 멤버 관리 불가")
            }
            // 대상 행은 그대로.
            let stillMember = try await Membership.query(on: app.db).filter(\.$organization.$id == orgID).filter(\.$user.$id == target).first()
            XCTAssertNotNil(stillMember)
        }
    }

    // MARK: - 권위적 authz / cross-tenant

    func testStaleOwnerCannotMutateAfterDemotion() async throws {
        try await withDB { app in
            let a = try await self.seedUser(app, "a@example.com")
            let b = try await self.seedUser(app, "b@example.com")
            let target = try await self.seedUser(app, "t@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [a, b], members: [target])
            let store = FluentOrgStore(database: app.db)

            // a를 DB에서 직접 member로 강등(세션 스냅샷은 여전히 owner라고 믿을 수 있음).
            let aMembership = try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$user.$id == a).first()
            aMembership?.role = .member
            try await aMembership?.update(on: app.db)

            // 이제 a가 멤버를 제거하려 하면 권위적 DB 읽기로 owner 집합에 없어 notFound(stale-session 차단).
            await XCTAssertThrowsErrorAsync(try await store.removeMember(org: org, caller: a, targetUserID: target)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    func testCrossTenantRemoveReturnsNotFound() async throws {
        try await withDB { app in
            let ownerA = try await self.seedUser(app, "a@example.com")
            let ownerB = try await self.seedUser(app, "b@example.com")
            let memberB = try await self.seedUser(app, "mb@example.com")
            _ = try await self.seedOrg(app, slug: "orga", owners: [ownerA])
            let orgB = try await self.seedOrg(app, slug: "orgb", owners: [ownerB], members: [memberB])
            let store = FluentOrgStore(database: app.db)
            // ownerA가 orgB의 멤버를 제거하려 하면 orgB owner 집합에 없어 notFound(403 아님).
            await XCTAssertThrowsErrorAsync(try await store.removeMember(org: orgB, caller: ownerA, targetUserID: memberB)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    // MARK: - 동시 강등 경합(keystone)

    func testConcurrentDemotionsSerializeAndKeepOneOwner() async throws {
        try await withDB { app in
            let a = try await self.seedUser(app, "a@example.com")
            let b = try await self.seedUser(app, "b@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [a, b])
            let store = FluentOrgStore(database: app.db)

            // a·b가 **동시에 자기 자신을 강등** 시도. FOR UPDATE(정렬 잠금)로 직렬화 → 먼저 성공한 쪽이 2→1로
            // 강등하면, 진 쪽은 자신이 마지막 owner가 되어 lastOwner로 거부된다(0 owner 방지).
            // 결과를 문자열로 분류해 **예기치 못한 DB 오류(deadlock 40P01/serialization 40001)를 성공으로 삼키지 않게** 한다.
            func selfDemote(_ who: UUID) async -> String {
                do { _ = try await store.changeRole(org: org, caller: who, targetUserID: who, newRole: .member); return "ok" }
                catch let e as OrgStoreError { return e == .lastOwner ? "lastOwner" : "orgError:\(e)" }
                catch { return "unexpected:\(String(reflecting: error))" }
            }
            async let r1 = selfDemote(a)
            async let r2 = selfDemote(b)
            let results = await [r1, r2].sorted()
            // 정확히 하나는 성공("ok"), 다른 하나는 lastOwner — deadlock/예외가 성공으로 둔갑하면 실패한다.
            XCTAssertEqual(results, ["lastOwner", "ok"], "정확히 하나 성공 + 하나 lastOwner(직렬화 증거, 예외 없음)")
            let finalOwners = try await self.ownerCount(app, org)
            XCTAssertEqual(finalOwners, 1, "최종 owner 1명 유지(0명 방지)")
        }
    }

    // MARK: - listAuditEvents (org 감사 조회 · owner 전용)

    func testListAuditEventsOwnerSeesOrgEvents() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            for i in 0..<3 { try await self.seedAudit(app, org: org, slug: "acme", action: "org.member.added", subject: "s\(i)") }
            let store = FluentOrgStore(database: app.db)
            let events = try await store.listAuditEvents(org: org, caller: owner, action: nil, page: 1, perPage: 50)
            XCTAssertEqual(events.count, 3)
            XCTAssertTrue(events.allSatisfy { $0.action == "org.member.added" })
            XCTAssertTrue(events.allSatisfy { $0.outcome == .success })
        }
    }

    func testListAuditEventsPaginatesWithoutOverlap() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            for i in 0..<3 { try await self.seedAudit(app, org: org, slug: "acme", action: "a", subject: "s\(i)") }
            let store = FluentOrgStore(database: app.db)
            let page1 = try await store.listAuditEvents(org: org, caller: owner, action: nil, page: 1, perPage: 2)
            let page2 = try await store.listAuditEvents(org: org, caller: owner, action: nil, page: 2, perPage: 2)
            XCTAssertEqual(page1.count, 2)
            XCTAssertEqual(page2.count, 1)
            // 결정적 총순서(createdAt desc, id desc)로 페이지 간 중복/누락이 없어야 한다.
            let ids = Set(page1.map(\.id)).union(page2.map(\.id))
            XCTAssertEqual(ids.count, 3, "페이지 간 중복/누락 없음")
        }
    }

    func testListAuditEventsFiltersByAction() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            try await self.seedAudit(app, org: org, slug: "acme", action: "org.member.added", subject: "s1")
            try await self.seedAudit(app, org: org, slug: "acme", action: "org.member.removed", subject: "s2")
            let store = FluentOrgStore(database: app.db)
            let filtered = try await store.listAuditEvents(org: org, caller: owner, action: "org.member.added", page: 1, perPage: 50)
            XCTAssertEqual(filtered.count, 1)
            XCTAssertEqual(filtered.first?.action, "org.member.added")
        }
    }

    func testListAuditEventsNonOwnerMemberReturnsNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            try await self.seedAudit(app, org: org, slug: "acme", action: "a", subject: "s")
            let store = FluentOrgStore(database: app.db)
            // 멤버(비-owner)는 감사 로그를 볼 수 없다 — notFound(역할 oracle 없음).
            await XCTAssertThrowsErrorAsync(try await store.listAuditEvents(org: org, caller: member, action: nil, page: 1, perPage: 50)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    func testListAuditEventsCrossTenantReturnsNotFound() async throws {
        try await withDB { app in
            let ownerA = try await self.seedUser(app, "a@example.com")
            let ownerB = try await self.seedUser(app, "b@example.com")
            _ = try await self.seedOrg(app, slug: "orga", owners: [ownerA])
            let orgB = try await self.seedOrg(app, slug: "orgb", owners: [ownerB])
            try await self.seedAudit(app, org: orgB, slug: "orgb", action: "a", subject: "s")
            let store = FluentOrgStore(database: app.db)
            // ownerA가 orgB 감사를 조회하려 하면 orgB owner가 아니라 notFound(cross-tenant 격리).
            await XCTAssertThrowsErrorAsync(try await store.listAuditEvents(org: orgB, caller: ownerA, action: nil, page: 1, perPage: 50)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    // MARK: - listPackages

    func testListPackagesReturnsPackagesAcrossOwnedScopesSortedByName() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let scopeA = PackageScope(organizationID: org, scope: try Scope("acme"))
            try await scopeA.create(on: app.db)
            let scopeB = PackageScope(organizationID: org, scope: try Scope("acme-labs"))
            try await scopeB.create(on: app.db)
            try await Package(scopeID: try scopeA.requireID(), name: try PackageName("networkkit"),
                              visibility: .public).create(on: app.db)
            try await Package(scopeID: try scopeB.requireID(), name: try PackageName("designtokens"),
                              visibility: .private).create(on: app.db)

            let store = FluentOrgStore(database: app.db)
            let packages = try await store.listPackages(org: org, caller: owner)

            XCTAssertEqual(packages.count, 2)
            // 이름순 정렬 — scope와 무관하게 designtokens < networkkit.
            XCTAssertEqual(packages.map(\.name), ["designtokens", "networkkit"])
            let networkkit = packages.first { $0.name == "networkkit" }
            XCTAssertEqual(networkkit?.scope, "acme")
            XCTAssertEqual(networkkit?.visibility, .public)
            let designtokens = packages.first { $0.name == "designtokens" }
            XCTAssertEqual(designtokens?.scope, "acme-labs")
            XCTAssertEqual(designtokens?.visibility, .private)
        }
    }

    func testListPackagesNonMemberReturnsNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let stranger = try await self.seedUser(app, "stranger@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let scope = PackageScope(organizationID: org, scope: try Scope("acme"))
            try await scope.create(on: app.db)
            try await Package(scopeID: try scope.requireID(), name: try PackageName("networkkit"),
                              visibility: .public).create(on: app.db)

            let store = FluentOrgStore(database: app.db)
            // 비-멤버는 목록 자체를 볼 수 없다(cross-tenant 격리, listScopes와 동일 정책).
            await XCTAssertThrowsErrorAsync(try await store.listPackages(org: org, caller: stranger)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    func testListPackagesReturnsEmptyWhenOrgOwnsNoScopes() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)
            let packages = try await store.listPackages(org: org, caller: owner)
            XCTAssertEqual(packages, [])
        }
    }

    // MARK: - createTokenAsOwner (#277 — 세션 인증 토큰 발급, 인가+삽입 원자성)

    func testCreateTokenAsOwnerSucceedsAndPersistsRow() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)
            let summary = try await store.createTokenAsOwner(
                org: org, caller: owner, name: "bootstrap", tokenHash: self.dummyHash("t1"),
                scopes: [.packageAdmin, .orgAdmin], expiresAt: nil)
            XCTAssertEqual(summary.name, "bootstrap")
            XCTAssertEqual(Set(summary.scopes), [.packageAdmin, .orgAdmin])
            let count = try await Token.query(on: app.db).filter(\.$organization.$id == org).count()
            XCTAssertEqual(count, 1, "실제 토큰 행이 삽입돼야 한다")
            // canonical scope(package:*/org:*) 행이 남으면 withDB의 정리 단계(autoRevert)가
            // WidenTokenScopeCheck를 legacy-only 제약으로 되돌리려다 이 행과 충돌해 실패한다 —
            // 다른 DB 테스트의 스키마 상태까지 오염시키므로 명시적으로 지운다.
            try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
        }
    }

    func testCreateTokenAsOwnerNonOwnerMemberReturnsNotFoundAndInsertsNothing() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            let store = FluentOrgStore(database: app.db)
            // listAuditEvents와 동일 정책 — 멤버(비-owner)는 notFound(역할 oracle 없음). 인가 실패 시 트랜잭션이
            // 롤백돼 토큰 행이 남지 않아야 한다(Codex #281 P1 — 인가와 삽입의 원자성).
            await XCTAssertThrowsErrorAsync(try await store.createTokenAsOwner(
                org: org, caller: member, name: "x", tokenHash: self.dummyHash("t2"),
                scopes: [.packagePublish], expiresAt: nil)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
            let count = try await Token.query(on: app.db).filter(\.$organization.$id == org).count()
            XCTAssertEqual(count, 0, "인가 실패 시 토큰 행이 남으면 안 된다")
        }
    }

    func testCreateTokenAsOwnerCrossTenantReturnsNotFound() async throws {
        try await withDB { app in
            let ownerA = try await self.seedUser(app, "a@example.com")
            let ownerB = try await self.seedUser(app, "b@example.com")
            _ = try await self.seedOrg(app, slug: "orga", owners: [ownerA])
            let orgB = try await self.seedOrg(app, slug: "orgb", owners: [ownerB])
            let store = FluentOrgStore(database: app.db)
            // ownerA가 orgB owner가 아니므로 notFound(cross-tenant 격리).
            await XCTAssertThrowsErrorAsync(try await store.createTokenAsOwner(
                org: orgB, caller: ownerA, name: "x", tokenHash: self.dummyHash("t3"),
                scopes: [.packagePublish], expiresAt: nil)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    func testCreateTokenAsOwnerNonMemberReturnsNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let stranger = try await self.seedUser(app, "stranger@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.createTokenAsOwner(
                org: org, caller: stranger, name: "x", tokenHash: self.dummyHash("t4"),
                scopes: [.packagePublish], expiresAt: nil)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    // MARK: - listTokensAsOwner / revokeTokenAsOwner (#222 — 세션 인증 토큰 목록·폐기)

    func testListTokensAsOwnerReturnsTokensForOrgOnly() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let otherOwner = try await self.seedUser(app, "other@example.com")
            let otherOrg = try await self.seedOrg(app, slug: "other", owners: [otherOwner])
            let store = FluentOrgStore(database: app.db)
            _ = try await store.createTokenAsOwner(org: org, caller: owner, name: "ci",
                tokenHash: self.dummyHash("l1"), scopes: [.packagePublish], expiresAt: nil)
            _ = try await store.createTokenAsOwner(org: otherOrg, caller: otherOwner, name: "other-org-token",
                tokenHash: self.dummyHash("l2"), scopes: [.packagePublish], expiresAt: nil)

            let tokens = try await store.listTokensAsOwner(org: org, caller: owner)
            XCTAssertEqual(tokens.count, 1, "다른 조직의 토큰이 섞이면 안 된다")
            XCTAssertEqual(tokens.first?.name, "ci")

            try await Token.query(on: app.db).filter(\.$organization.$id ~~ [org, otherOrg]).delete()
        }
    }

    func testListTokensAsOwnerNonOwnerReturnsNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            let store = FluentOrgStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.listTokensAsOwner(org: org, caller: member)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    func testListMembersAsOwnerReturnsUsersOfOrgOnly() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            let otherOwner = try await self.seedUser(app, "other@example.com")
            _ = try await self.seedOrg(app, slug: "other", owners: [otherOwner])
            let store = FluentOrgStore(database: app.db)

            let members = try await store.listMembersAsOwner(org: org, caller: owner)
            XCTAssertEqual(Set(members.map(\.email)), ["owner@example.com", "m@example.com"], "다른 조직의 멤버가 섞이면 안 된다")
            XCTAssertEqual(members.first { $0.email == "owner@example.com" }?.role, .owner)

            await XCTAssertThrowsErrorAsync(try await store.listMembersAsOwner(org: org, caller: member)) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
        }
    }

    func testRevokeTokenAsOwnerSoftDeletesRow() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)
            let summary = try await store.createTokenAsOwner(org: org, caller: owner, name: "ci",
                tokenHash: self.dummyHash("r1"), scopes: [.packagePublish], expiresAt: nil)

            try await store.revokeTokenAsOwner(org: org, caller: owner, tokenID: summary.id)

            let token = try await Token.find(summary.id, on: app.db)
            XCTAssertNotNil(token?.revokedAt, "폐기 후 revokedAt이 설정돼야 한다(하드 삭제 아님)")
            try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
        }
    }

    func testRevokeTokenAsOwnerIsIdempotent() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentOrgStore(database: app.db)
            let summary = try await store.createTokenAsOwner(org: org, caller: owner, name: "ci",
                tokenHash: self.dummyHash("r2"), scopes: [.packagePublish], expiresAt: nil)

            try await store.revokeTokenAsOwner(org: org, caller: owner, tokenID: summary.id)
            let firstRevokedAt = try await Token.find(summary.id, on: app.db)?.revokedAt
            // 두 번째 호출도 에러 없이 성공하고 기존 revokedAt을 보존해야 한다(FluentTokenStore.revoke와 동일 계약).
            try await store.revokeTokenAsOwner(org: org, caller: owner, tokenID: summary.id)
            let secondRevokedAt = try await Token.find(summary.id, on: app.db)?.revokedAt
            XCTAssertEqual(firstRevokedAt, secondRevokedAt)

            try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
        }
    }

    func testRevokeTokenAsOwnerCrossTenantTokenReturnsTokenNotFound() async throws {
        try await withDB { app in
            let ownerA = try await self.seedUser(app, "a@example.com")
            let orgA = try await self.seedOrg(app, slug: "orga", owners: [ownerA])
            let ownerB = try await self.seedUser(app, "b@example.com")
            let orgB = try await self.seedOrg(app, slug: "orgb", owners: [ownerB])
            let store = FluentOrgStore(database: app.db)
            let summary = try await store.createTokenAsOwner(org: orgB, caller: ownerB, name: "b-token",
                tokenHash: self.dummyHash("r3"), scopes: [.packagePublish], expiresAt: nil)

            // orgA owner가 orgB 소속 토큰을 폐기 시도 — 자기 조직 owner이므로 org 인가는 통과하지만
            // 토큰이 이 조직 소속이 아니므로 TokenStoreError.notFound(존재 oracle 없음).
            await XCTAssertThrowsErrorAsync(
                try await store.revokeTokenAsOwner(org: orgA, caller: ownerA, tokenID: summary.id)
            ) { error in
                XCTAssertEqual(error as? TokenStoreError, .notFound)
            }
            try await Token.query(on: app.db).filter(\.$organization.$id == orgB).delete()
        }
    }

    func testRevokeTokenAsOwnerNonOwnerReturnsOrgNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "owner@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            let store = FluentOrgStore(database: app.db)
            let summary = try await store.createTokenAsOwner(org: org, caller: owner, name: "ci",
                tokenHash: self.dummyHash("r4"), scopes: [.packagePublish], expiresAt: nil)

            await XCTAssertThrowsErrorAsync(
                try await store.revokeTokenAsOwner(org: org, caller: member, tokenID: summary.id)
            ) { error in
                XCTAssertEqual(error as? OrgStoreError, .notFound)
            }
            let token = try await Token.find(summary.id, on: app.db)
            XCTAssertNil(token?.revokedAt, "인가 실패 시 폐기되면 안 된다")
            try await Token.query(on: app.db).filter(\.$organization.$id == org).delete()
        }
    }
    /// #322 — 예약 스코프는 `invalidSlug` 가 아니라 **전용 오류**로 거부되어야 한다.
    ///
    /// `invalidSlug` 로 뭉개면 "slug 형식이 올바르지 않다"고만 안내되어, 사용자는 형식을 아무리
    /// 고쳐도 통과하지 못하면서 이유를 알 수 없다. 그리고 **DB 를 건드리기 전에** 거부해야 한다 —
    /// 조직만 만들어지고 스코프는 못 잡는 어중간한 상태가 남으면 안 된다.
    func testClaimingReservedScopeFailsWithDedicatedErrorAndCreatesNothing() async throws {
        try await withDB { app in
            let db = app.db
            let store = FluentOrgStore(database: db)
            let userID = try await self.seedUser(app, "reserved-scope@example.com")

            let before = try await Organization.query(on: db).count()
            do {
                _ = try await store.createOrg(name: "API Org", slug: "api", ownerUserID: userID, claimScope: true)
                XCTFail("예약 스코프 'api' 클레임이 성공했다")
            } catch let error as OrgStoreError {
                XCTAssertEqual(error, .reservedScope, "invalidSlug 로 뭉개면 사용자가 이유를 알 수 없다")
            }
            let after = try await Organization.query(on: db).count()
            XCTAssertEqual(after, before, "거부됐는데 조직이 만들어졌다 — DB 를 건드리기 전에 막아야 한다")

            // 대조군: 예약어가 아니면 같은 경로가 정상 동작한다(과잉 차단이 아님).
            let ok = try await store.createOrg(name: "Api Tools", slug: "api-tools", ownerUserID: userID, claimScope: true)
            XCTAssertEqual(ok.claimedScope, "api-tools")
        }
    }

}
