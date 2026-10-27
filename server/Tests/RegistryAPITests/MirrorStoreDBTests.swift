import XCTVapor
import Fluent
import FluentPostgresDriver
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentMirrorStore``의 **Postgres 통합** 테스트(#74). 테넌트 인가(owner 쓰기·멤버 읽기·cross-tenant 격리)와
/// 이름 유일성·진단 조회 멤버 게이트를 실 DB로 검증한다. CI엔 DB가 없으므로 게이트 미충족 시 XCTSkip.
final class MirrorStoreDBTests: XCTestCase {
    private func withDB(_ body: (Application) async throws -> Void) async throws {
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
    private func seedUser(_ app: Application, _ email: String) async throws -> UUID {
        let u = User(email: email, name: email); try await u.create(on: app.db); return try u.requireID()
    }

    private func seedOrg(_ app: Application, slug: String, owners: [UUID], members: [UUID] = []) async throws -> UUID {
        let org = try Organization(name: slug, slug: slug); try await org.create(on: app.db)
        let orgID = try org.requireID()
        for o in owners { try await Membership(userID: o, organizationID: orgID, role: .owner).create(on: app.db) }
        for m in members { try await Membership(userID: m, organizationID: orgID, role: .member).create(on: app.db) }
        return orgID
    }

    private enum AuditInsertFailure: Error, Equatable { case injected }

    private struct RejectAuditInsert: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: db)
            throw AuditInsertFailure.injected
        }
    }

    func testConfigurationChangesPersistRequiredAuditEvents() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentMirrorStore(database: app.db, clientIP: "203.0.113.9")
            let mirror = try await store.createMirror(org: org, caller: owner, name: "up", kind: .registry, upstreamURL: "https://mirror.example.com")
            _ = try await store.updateMirror(org: org, caller: owner, mirrorID: mirror.id, upstreamURL: "https://changed.example.com")
            try await store.deleteMirror(org: org, caller: owner, mirrorID: mirror.id)
            let events = try await AuditEvent.query(on: app.db).sort(\.$createdAt).all()
            XCTAssertTrue(events.allSatisfy { $0.outcome == .success })
            XCTAssertEqual(events.map(\.action), ["mirror.created", "mirror.updated", "mirror.deleted"])
            XCTAssertEqual(events.map(\.subject), ["up", "up", mirror.id.uuidString])
            XCTAssertEqual(events.map(\.detail), ["kind=registry", nil, nil])
            for event in events {
                XCTAssertEqual(event.$organization.id, org)
                XCTAssertEqual(event.organizationLabel, "acme")
                XCTAssertEqual(event.$actor.id, owner)
                XCTAssertEqual(event.actorLabel, "o@example.com")
                XCTAssertNotNil(event.createdAt)
                XCTAssertEqual(event.ip, "203.0.113.9")
            }
        }
    }

    func testConfigurationChangesRollBackWhenAuditInsertFails() async throws {
        for operation in ["create", "update", "delete"] {
            try await withDB { app in
                let owner = try await self.seedUser(app, "o@example.com")
                let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
                var id: UUID?
                if operation != "create" {
                    id = try await FluentMirrorStore(database: app.db).createMirror(org: org, caller: owner, name: "up", kind: .registry, upstreamURL: "https://mirror.example.com").id
                }
                let before = try await FluentMirrorStore(database: app.db).listMirrors(org: org, caller: owner)
                let beforeEvents = try await AuditEvent.query(on: app.db).all().map { try $0.requireID() }
                app.databases.middleware.use(RejectAuditInsert(), on: .psql)
                let store = FluentMirrorStore(database: app.db)
                do {
                    switch operation {
                    case "create": _ = try await store.createMirror(org: org, caller: owner, name: "up", kind: .registry, upstreamURL: "https://mirror.example.com")
                    case "update": _ = try await store.updateMirror(org: org, caller: owner, mirrorID: XCTUnwrap(id), upstreamURL: "https://changed.example.com")
                    default: try await store.deleteMirror(org: org, caller: owner, mirrorID: XCTUnwrap(id))
                    }
                    XCTFail("Mirror configuration mutation must fail when audit insert fails: \(operation)")
                } catch { XCTAssertEqual(error as? AuditInsertFailure, .injected) }
                let after = try await store.listMirrors(org: org, caller: owner)
                XCTAssertEqual(after, before)
                let events = try await AuditEvent.query(on: app.db).all().map { try $0.requireID() }
                XCTAssertEqual(Set(events), Set(beforeEvents))
            }
        }
    }

    func testCreateAndListByOwner() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentMirrorStore(database: app.db)
            let created = try await store.createMirror(org: org, caller: owner, name: "up", kind: .registry, upstreamURL: "https://mirror.example.com")
            XCTAssertEqual(created.name, "up")
            XCTAssertEqual(created.kind, .registry)
            let list = try await store.listMirrors(org: org, caller: owner)
            XCTAssertEqual(list.count, 1)
        }
    }

    func testCreateByNonOwnerReturnsNotFound() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            let store = FluentMirrorStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.createMirror(org: org, caller: member, name: "x", kind: .git, upstreamURL: "https://git.example.com/o/r")) { e in
                XCTAssertEqual(e as? MirrorStoreError, .notFound, "멤버(비-owner)는 미러 생성 불가")
            }
        }
    }

    func testDuplicateNameReturnsNameTaken() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentMirrorStore(database: app.db)
            _ = try await store.createMirror(org: org, caller: owner, name: "dup", kind: .registry, upstreamURL: "https://a.example.com")
            await XCTAssertThrowsErrorAsync(try await store.createMirror(org: org, caller: owner, name: "dup", kind: .registry, upstreamURL: "https://b.example.com")) { e in
                XCTAssertEqual(e as? MirrorStoreError, .nameTaken)
            }
        }
    }

    func testCrossTenantDeleteReturnsNotFound() async throws {
        try await withDB { app in
            let a = try await self.seedUser(app, "a@example.com")
            let b = try await self.seedUser(app, "b@example.com")
            let orgA = try await self.seedOrg(app, slug: "orga", owners: [a])
            let orgB = try await self.seedOrg(app, slug: "orgb", owners: [b])
            let store = FluentMirrorStore(database: app.db)
            let mine = try await store.createMirror(org: orgB, caller: b, name: "up", kind: .registry, upstreamURL: "https://m.example.com")
            // ownerA가 orgA 스코프로 orgB의 미러를 지우려 하면 notFound(cross-tenant — org 스코프 조회로 격리).
            await XCTAssertThrowsErrorAsync(try await store.deleteMirror(org: orgA, caller: a, mirrorID: mine.id)) { e in
                XCTAssertEqual(e as? MirrorStoreError, .notFound)
            }
        }
    }

    func testRegistryMirrorMapIsMemberGated() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let outsider = try await self.seedUser(app, "x@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentMirrorStore(database: app.db)
            let dep = try RepositoryURL("https://github.com/a/b")
            // 멤버 아님 → notFound.
            await XCTAssertThrowsErrorAsync(try await store.registryMirrorMap(org: org, caller: outsider, for: [dep])) { e in
                XCTAssertEqual(e as? MirrorStoreError, .notFound)
            }
            // 멤버 + 매핑 없음 → 빈 맵(위반은 컨트롤러가 판정).
            let map = try await store.registryMirrorMap(org: org, caller: owner, for: [dep])
            XCTAssertTrue(map.mappings.isEmpty)
        }
    }

    /// scope+package+repository mapping을 심는다(진단 해소용).
    private func seedMappedPackage(_ app: Application, org: UUID, scope: String, name: String,
                                   visibility: PackageVisibility, repoURL: String) async throws {
        let ps = PackageScope(organizationID: org, scope: try Scope(scope)); try await ps.create(on: app.db)
        let pkg = Package(scopeID: try ps.requireID(), name: try PackageName(name), visibility: visibility)
        try await pkg.create(on: app.db)
        try await RepositoryMapping(packageID: try pkg.requireID(), repositoryURL: try RepositoryURL(repoURL)).create(on: app.db)
    }

    func testRegistryMirrorMapExcludesOtherOrgPrivate() async throws {
        // F1(Codex #219 P1): 진단은 타 org의 private 패키지를 해소·노출하지 않는다(anti-enumeration).
        try await withDB { app in
            let a = try await self.seedUser(app, "a@example.com")
            let b = try await self.seedUser(app, "b@example.com")
            let orgA = try await self.seedOrg(app, slug: "orga", owners: [a])
            let orgB = try await self.seedOrg(app, slug: "orgb", owners: [b])
            try await self.seedMappedPackage(app, org: orgB, scope: "teamb", name: "secret", visibility: .private, repoURL: "https://github.com/orgb/secret")
            try await self.seedMappedPackage(app, org: orgB, scope: "oss", name: "lib", visibility: .public, repoURL: "https://github.com/pub/lib")
            let store = FluentMirrorStore(database: app.db)
            let priv = try RepositoryURL("https://github.com/orgb/secret")
            let pub = try RepositoryURL("https://github.com/pub/lib")

            // orgA 멤버는 orgB private을 해소 못함(누출 방지), 공개는 해소.
            let mapA = try await store.registryMirrorMap(org: orgA, caller: a, for: [priv, pub])
            XCTAssertNil(mapA.mapping(for: priv), "타 org private은 미해소")
            XCTAssertNotNil(mapA.mapping(for: pub), "공개 패키지는 해소")
            // orgB owner는 자기 org private 해소.
            let mapB = try await store.registryMirrorMap(org: orgB, caller: b, for: [priv])
            XCTAssertEqual(mapB.mapping(for: priv)?.name.value, "secret")
        }
    }

    func testCreateWhitespaceURLReturnsInvalidUpstream() async throws {
        // F3(Codex #219): 경로 공백 URL은 DB CHECK가 거부 → init 검증이 먼저 걸러 422(500 아님).
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentMirrorStore(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.createMirror(org: org, caller: owner, name: "up", kind: .registry, upstreamURL: "https://mirror.example.com/a b")) { e in
                XCTAssertEqual(e as? MirrorStoreError, .invalidUpstream)
            }
        }
    }
}
