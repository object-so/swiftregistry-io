import XCTVapor
import Fluent
import FluentPostgresDriver
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentJFrogStore``의 **Postgres 통합** 테스트(#81). 테넌트 인가(owner 쓰기·멤버 읽기·cross-tenant 격리)와
/// 이름 유일성·진단 조회 멤버 게이트를 실 DB로 검증한다. CI엔 DB가 없으므로 게이트 미충족 시 XCTSkip.
final class JFrogStoreDBTests: XCTestCase {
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

    private func input(name: String = "acme") -> JFrogInput {
        JFrogInput(name: name, baseURL: "https://acme.jfrog.io/swift", repositoryKey: "swift-virtual",
                   storeType: .virtual, authReference: .init(kind: "keychainReference", identifier: "jfrog-token"))
    }

    func testCRUDAndDuplicateNames() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentJFrogStore(database: app.db)
            let created = try await store.create(org: org, caller: owner, input: self.input())
            XCTAssertEqual(created.authReferenceKind, "keychainReference")
            let fetched = try await store.get(org: org, caller: owner, id: created.id, ownerOnly: false)
            XCTAssertEqual(fetched.id, created.id)
            let listed = try await store.list(org: org, caller: owner)
            XCTAssertEqual(listed.count, 1)
            await XCTAssertThrowsErrorAsync(try await store.create(org: org, caller: owner, input: self.input())) { error in
                XCTAssertEqual(error as? JFrogStoreError, .nameTaken)
            }
            let updated = try await store.update(org: org, caller: owner, id: created.id,
                input: JFrogPatch(name: "renamed", baseURL: nil, repositoryKey: nil, storeType: nil, authReference: nil))
            XCTAssertEqual(updated.name, "renamed")
            XCTAssertEqual(updated.baseURL, created.baseURL)
            try await store.delete(org: org, caller: owner, id: created.id)
            let remaining = try await store.list(org: org, caller: owner)
            XCTAssertTrue(remaining.isEmpty)
        }
    }

    func testOwnerMemberAndCrossTenantGates() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let member = try await self.seedUser(app, "m@example.com")
            let outsider = try await self.seedUser(app, "x@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner], members: [member])
            let otherOrg = try await self.seedOrg(app, slug: "other", owners: [owner])
            let store = FluentJFrogStore(database: app.db)
            let integration = try await store.create(org: org, caller: owner, input: self.input())
            let listed = try await store.list(org: org, caller: member)
            XCTAssertEqual(listed.count, 1)
            _ = try await store.get(org: org, caller: member, id: integration.id, ownerOnly: false)
            await XCTAssertThrowsErrorAsync(try await store.get(org: org, caller: member, id: integration.id, ownerOnly: true)) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.create(org: org, caller: member, input: self.input(name: "second"))) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.update(org: org, caller: member, id: integration.id,
                input: JFrogPatch(name: "renamed", baseURL: nil, repositoryKey: nil, storeType: nil, authReference: nil))) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.delete(org: org, caller: member, id: integration.id)) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.list(org: org, caller: outsider)) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.get(org: otherOrg, caller: owner, id: integration.id, ownerOnly: false)) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.update(org: otherOrg, caller: owner, id: integration.id,
                input: JFrogPatch(name: "renamed", baseURL: nil, repositoryKey: nil, storeType: nil, authReference: nil))) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
            await XCTAssertThrowsErrorAsync(try await store.delete(org: otherOrg, caller: owner, id: integration.id)) { error in
                XCTAssertEqual(error as? JFrogStoreError, .notFound)
            }
        }
    }

    func testInvalidInputDoesNotPersist() async throws {
        try await withDB { app in
            let owner = try await self.seedUser(app, "o@example.com")
            let org = try await self.seedOrg(app, slug: "acme", owners: [owner])
            let store = FluentJFrogStore(database: app.db)
            let invalid = JFrogInput(name: "acme", baseURL: "https://acme.jfrog.io", repositoryKey: "swift", storeType: .virtual,
                                     authReference: .init(kind: "serverSecretID", identifier: "unsupported"))
            await XCTAssertThrowsErrorAsync(try await store.create(org: org, caller: owner, input: invalid)) { error in
                XCTAssertEqual(error as? JFrogStoreError, .invalidInput)
            }
            let existing = try await store.create(org: org, caller: owner, input: self.input())
            await XCTAssertThrowsErrorAsync(try await store.update(org: org, caller: owner, id: existing.id,
                input: JFrogPatch(name: nil, baseURL: "https://127.0.0.1", repositoryKey: nil, storeType: nil, authReference: nil))) { error in
                XCTAssertEqual(error as? JFrogStoreError, .invalidInput)
            }
            let fetched = try await store.get(org: org, caller: owner, id: existing.id, ownerOnly: false)
            XCTAssertEqual(fetched.baseURL, existing.baseURL)
        }
    }
}
