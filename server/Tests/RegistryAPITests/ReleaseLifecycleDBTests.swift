import Fluent
import FluentPostgresDriver
import RegistryCore
import SQLKit
import Vapor
import XCTest
import XCTVapor
@testable import RegistryAPI

final class ReleaseLifecycleDBTests: XCTestCase {
    private func withDB(_ body: (Application, UUID, UUID, UUID, UUID) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Requires an explicitly enabled disposable PostgreSQL database")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let owner = User(email: "lifecycle-owner@example.invalid", name: "owner")
            let member = User(email: "lifecycle-member@example.invalid", name: "member")
            try await owner.create(on: app.db); try await member.create(on: app.db)
            let org = try Organization(name: "Lifecycle", slug: "lifecycle")
            let other = try Organization(name: "Other", slug: "other")
            try await org.create(on: app.db); try await other.create(on: app.db)
            let orgID = try org.requireID(), otherID = try other.requireID()
            let ownerID = try owner.requireID(), memberID = try member.requireID()
            try await Membership(userID: ownerID, organizationID: orgID, role: .owner).create(on: app.db)
            try await Membership(userID: memberID, organizationID: orgID, role: .member).create(on: app.db)
            try await Membership(userID: ownerID, organizationID: otherID, role: .owner).create(on: app.db)
            let scope = PackageScope(organizationID: orgID, scope: try Scope("lifecycle"))
            try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("lib"), visibility: .private)
            try await package.create(on: app.db)
            try await Release(packageID: try package.requireID(), version: try SemanticVersion("1.0.0")).create(on: app.db)
            try await body(app, orgID, otherID, ownerID, memberID)
        } catch {
            try? await app.autoRevert(); try? await app.asyncShutdown(); throw error
        }
        try await app.autoRevert(); try await app.asyncShutdown()
    }

    func testYankAndRestorePersistOneAuditPerActualTransition() async throws {
        try await withDB { app, org, _, owner, _ in
            let store = FluentReleaseLifecycleStore(database: app.db, clientIP: "203.0.113.9")
            let yanked = try await store.setYanked(org: org, caller: owner, scope: "lifecycle", name: "lib", version: "1.0.0", isYanked: true)
            XCTAssertTrue(yanked.isYanked)
            _ = try await store.setYanked(org: org, caller: owner, scope: "lifecycle", name: "lib", version: "1.0.0", isYanked: true)
            let restored = try await store.setYanked(org: org, caller: owner, scope: "lifecycle", name: "lib", version: "1.0.0", isYanked: false)
            XCTAssertFalse(restored.isYanked)
            let events = try await AuditEvent.query(on: app.db).sort(\.$createdAt).all()
            XCTAssertEqual(events.map(\.action), ["package.release.yanked", "package.release.unyanked"])
            XCTAssertTrue(events.allSatisfy { $0.outcome == .success && $0.subject == "lifecycle/lib@1.0.0" && $0.$organization.id == org && $0.$actor.id == owner && $0.ip == "203.0.113.9" })
            let releaseCount = try await Release.query(on: app.db).count()
            XCTAssertEqual(releaseCount, 1)
        }
    }

    private enum AuditFailure: Error { case injected }
    private struct FailAudit: AsyncModelMiddleware {
        func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            try await next.create(model, on: db)
            throw AuditFailure.injected
        }
    }

    func testAuditFailureRollsBackReleaseAndAudit() async throws {
        try await withDB { app, org, _, owner, _ in
            app.databases.middleware.use(FailAudit())
            let store = FluentReleaseLifecycleStore(database: app.db)
            do {
                _ = try await store.setYanked(org: org, caller: owner, scope: "lifecycle", name: "lib", version: "1.0.0", isYanked: true)
                XCTFail("Audit failure must escape the transaction")
            } catch is AuditFailure {}
            let release = try await Release.query(on: app.db).first()
            XCTAssertEqual(release?.isYanked, false)
            let auditCount = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(auditCount, 0)
        }
    }

    func testNonOwnerAndCrossTenantCannotChangeRelease() async throws {
        try await withDB { app, org, other, owner, member in
            let store = FluentReleaseLifecycleStore(database: app.db)
            for (tenant, caller) in [(org, member), (other, owner), (org, UUID())] {
                do {
                    _ = try await store.setYanked(org: tenant, caller: caller, scope: "lifecycle", name: "lib", version: "1.0.0", isYanked: true)
                    XCTFail("Unauthorized lifecycle mutation must fail")
                } catch ReleaseLifecycleError.notFound {}
            }
            let release = try await Release.query(on: app.db).first()
            XCTAssertEqual(release?.isYanked, false)
            let auditCount = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(auditCount, 0)
        }
    }
    func testAuthorizationPrecedesCoordinatesAndMissingReleaseDoesNotAudit() async throws {
        try await withDB { app, org, _, owner, member in
            let store = FluentReleaseLifecycleStore(database: app.db)
            do {
                _ = try await store.release(org: org, caller: member, scope: "!", name: "!", version: "!")
                XCTFail("Unauthorized callers must not get coordinate validation")
            } catch ReleaseLifecycleError.notFound {}
            do {
                _ = try await store.release(org: org, caller: owner, scope: "!", name: "!", version: "!")
                XCTFail("Authorized invalid coordinates must fail")
            } catch ReleaseLifecycleError.invalidInput {}
            do {
                _ = try await store.setYanked(org: org, caller: owner, scope: "lifecycle", name: "missing", version: "1.0.0", isYanked: true)
                XCTFail("Missing release must not be created")
            } catch ReleaseLifecycleError.notFound {}
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testManagementHTTPYankPersistsStateAndRejectsMissingCSRF() async throws {
        try await withDB { app, org, _, owner, _ in
            RegistryRouting.installProblemRenderer(app)
            app.tokenHasher = MirrorRouteTests.testHasher()
            let actor = AuthenticatedActor(userID: owner, email: "lifecycle-owner@example.invalid", name: "owner", memberships: [])
            app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
            try routes(app)
            let path = "api/orgs/\(org)/packages/lifecycle/lib/releases/1.0.0"
            try await app.test(.GET, path, beforeRequest: SigningRouteTests.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers[.cacheControl].first, "private, no-store")
            })
            try await app.test(.PATCH, path, beforeRequest: { req in
                SigningRouteTests.session(&req)
                try req.content.encode(["isYanked": true])
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"isYanked\":true"))
            })
            let yanked = try await Release.query(on: app.db).first()
            XCTAssertEqual(yanked?.isYanked, true)
            try await app.test(.PATCH, path, beforeRequest: { req in
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
                try req.content.encode(["isYanked": false])
            }, afterResponse: { res async in XCTAssertEqual(res.status, .forbidden) })
            let afterCSRF = try await Release.query(on: app.db).first()
            XCTAssertEqual(afterCSRF?.isYanked, true)
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }

    private func installHTTP(_ app: Application, caller: UUID) throws {
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = MirrorRouteTests.testHasher()
        let actor = AuthenticatedActor(userID: caller, email: "fixture@example.invalid", name: "fixture", memberships: [])
        app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
        try routes(app)
    }

    func testHTTPHidesNonOwnerBeforeParsingLargeOrInvalidBody() async throws {
        try await withDB { app, org, _, _, member in
            try self.installHTTP(app, caller: member)
            let path = "api/orgs/\(org)/packages/lifecycle/lib/releases/1.0.0"
            for body in ["invalid", String(repeating: "x", count: 2048)] {
                try await app.test(.PATCH, path, beforeRequest: { req in
                    SigningRouteTests.session(&req); req.body.writeString(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
            }
            let release = try await Release.query(on: app.db).first()
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(release?.isYanked, false); XCTAssertEqual(count, 0)
        }
    }

    func testHTTPOwnerInputErrorsDoNotMutateRelease() async throws {
        try await withDB { app, org, _, owner, _ in
            try self.installHTTP(app, caller: owner)
            let path = "api/orgs/\(org)/packages/lifecycle/lib/releases/1.0.0"
            for (body, status) in [("invalid", HTTPResponseStatus.badRequest), ("{}", .badRequest), (String(repeating: "x", count: 2048), .payloadTooLarge)] {
                try await app.test(.PATCH, path, beforeRequest: { req in
                    SigningRouteTests.session(&req); req.body.writeString(body)
                }, afterResponse: { res async in XCTAssertEqual(res.status, status) })
            }
            try await app.test(.PATCH, path, beforeRequest: { req in
                SigningRouteTests.session(&req); req.headers.contentType = .plainText
                req.body.writeString("{\"isYanked\":true}")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
            let release = try await Release.query(on: app.db).first()
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(release?.isYanked, false); XCTAssertEqual(count, 0)
        }
    }

    func testHTTPAuditFailureReturnsGeneric500AndRollsBack() async throws {
        try await withDB { app, org, _, owner, _ in
            try self.installHTTP(app, caller: owner)
            app.databases.middleware.use(FailAudit())
            let path = "api/orgs/\(org)/packages/lifecycle/lib/releases/1.0.0"
            try await app.test(.PATCH, path, beforeRequest: { req in
                SigningRouteTests.session(&req); try req.content.encode(["isYanked": true])
            }, afterResponse: { res async in
                XCTAssertEqual(res.status, .internalServerError)
                XCTAssertFalse(res.body.string.contains("injected"))
                XCTAssertFalse(res.body.string.contains("swr_valid"))
            })
            let release = try await Release.query(on: app.db).first()
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(release?.isYanked, false); XCTAssertEqual(count, 0)
        }
    }

}
