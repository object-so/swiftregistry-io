import Fluent
import Crypto
import FluentPostgresDriver
import RegistryCore
import SQLKit
import Vapor
import XCTest
import XCTVapor
@testable import RegistryAPI

class ReleaseLifecycleDBTestCase: XCTestCase {
    func withDB(_ body: (Application, UUID, UUID, UUID, UUID) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Requires an explicitly enabled disposable PostgreSQL database")
        }
        let app = try await Application.make(.testing)
        do {
            // Lock holders, competing transactions and observers need independent connections.
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 4), as: .psql)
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

    func installHTTP(_ app: Application, caller: UUID) throws {
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = MirrorRouteTests.testHasher()
        let actor = AuthenticatedActor(userID: caller, email: "fixture@example.invalid", name: "fixture", memberships: [])
        app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: actor) }
        try routes(app)
    }
}

final class ReleaseLifecycleDBTests: ReleaseLifecycleDBTestCase {
    func testListRepositoryLinksFromPersistedMappingAndLatestLiveMetadata() async throws {
        try await withDB { app, org, _, _, _ in
            let scope = PackageScope(organizationID: org, scope: try Scope("links"))
            try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("source"), visibility: .public)
            try await package.create(on: app.db)
            let packageID = try package.requireID()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let metadata = #"{"repositoryURLs":["https://example.com/repository","https://github.com/mona/canonical","https://example.com/repository"]}"#
            for version in ["1.0.0", "2.0.0"] {
                let release = Release(packageID: packageID, version: try SemanticVersion(version))
                try await release.create(on: app.db)
                let releaseID = try release.requireID()
                try await sql.raw("UPDATE releases SET metadata = \(bind: metadata)::jsonb, metadata_raw = \(bind: metadata) WHERE id = \(bind: releaseID)").run()
            }
            app.registryBaseURL = "https://registry.test"
            RegistryRouting.installProblemRenderer(app)
            try RegistryRouting.group(app).register(collection: PackageController())
            let mapping = RepositoryMapping(packageID: packageID, repositoryURL: try RepositoryURL("https://github.com/mona/canonical"))
            try await mapping.create(on: app.db)
            let newestRow = try await Release.query(on: app.db)
                .filter(\.$package.$id == packageID).filter(\.$version == "2.0.0").first()
            let newest = try XCTUnwrap(newestRow)
            newest.isYanked = true
            try await newest.update(on: app.db)
            let yankedMetadata = #"{"repositoryURLs":["https://example.com/yanked"]}"#
            let newestID = try newest.requireID()
            try await sql.raw("UPDATE releases SET metadata = \(bind: yankedMetadata)::jsonb, metadata_raw = \(bind: yankedMetadata) WHERE id = \(bind: newestID)").run()
            try await app.test(.GET, "links/source", headers: ["Accept": "application/vnd.swift.registry.v1+json"]) { res async in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(res.headers[.link], ["<https://github.com/mona/canonical>; rel=\"canonical\", <https://example.com/repository>; rel=\"alternate\", <https://registry.test/links/source/1.0.0>; rel=\"latest-version\""])
            }
        }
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

    func testRegistryYankAndRestorePreserveArtifactRowAndServedBytes() async throws {
        try await withDB { app, org, _, owner, _ in
            let packageRow = try await RegistryCore.Package.query(on: app.db).first()
            let package = try XCTUnwrap(packageRow)
            package.visibility = .public
            try await package.update(on: app.db)
            let releaseRow = try await Release.query(on: app.db).first()
            let release = try XCTUnwrap(releaseRow)
            let releaseID = try release.requireID(), packageID = try package.requireID()
            let bytes: [UInt8] = [1, 2, 3, 4]
            let checksum = SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
            let key = "lifecycle/lib/1.0.0/source.zip"
            let artifact = try Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: checksum, byteSize: bytes.count, storageKey: key)
            try await artifact.create(on: app.db)
            let artifactID = try artifact.requireID()
            let originalCreatedAt = try await Artifact.find(artifactID, on: app.db)?.createdAt
            let storage = InMemoryArtifactStore()
            try await storage.put(storageKey: key, bytes: bytes, contentType: "application/zip")
            app.packageQueryFactory = { req in FluentPackageQuery(database: req.db) }
            app.registryBaseURL = "https://registry.test"
            app.artifactStoreFactory = { _ in storage }
            configureTransferLedger(app)
            try self.installHTTP(app, caller: owner)
            let path = "api/orgs/\(org)/packages/lifecycle/lib/releases/1.0.0"
            for yanked in [false, true, false] {
                try await app.test(.PATCH, path, beforeRequest: { req in
                    SigningRouteTests.session(&req); try req.content.encode(["isYanked": yanked])
                }, afterResponse: { res async in XCTAssertEqual(res.status, .ok) })
                try await app.test(.GET, "lifecycle/lib/1.0.0.zip", afterResponse: { res async in
                    XCTAssertEqual(res.status, yanked ? .gone : .ok)
                    if !yanked { XCTAssertEqual(Array(res.body.readableBytesView), bytes) }
                })
            }
            let finalArtifactRow = try await Artifact.find(artifactID, on: app.db)
            let finalArtifact = try XCTUnwrap(finalArtifactRow)
            XCTAssertEqual(finalArtifact.$release.id, releaseID)
            XCTAssertEqual(finalArtifact.storageKey, key); XCTAssertEqual(finalArtifact.checksum, checksum)
            XCTAssertEqual(finalArtifact.byteSize, bytes.count); XCTAssertEqual(finalArtifact.createdAt, originalCreatedAt)
            let finalReleaseRow = try await Release.find(releaseID, on: app.db)
            let finalRelease = try XCTUnwrap(finalReleaseRow)
            XCTAssertEqual(finalRelease.$package.id, packageID); XCTAssertEqual(finalRelease.version, "1.0.0")
        }
    }

    private actor DemotionGate {
        var locked = false
        var released = false
        func markLocked() { locked = true }
        func release() { released = true }
    }
    private enum ConcurrencyFailure: Error { case deadline }

    func testConcurrentOwnerDemotionBlocksAndThenDeniesYank() async throws {
        try await withDB { app, org, _, owner, _ in
            let secondOwner = User(email: "second-owner@example.invalid", name: "second")
            try await secondOwner.create(on: app.db)
            try await Membership(userID: secondOwner.requireID(), organizationID: org, role: .owner).create(on: app.db)
            let gate = DemotionGate()
            let demotion = Task {
                try await app.db.transaction { tx in
                    let sql = tx as! any SQLDatabase
                    try await sql.raw("SET LOCAL statement_timeout = '15000ms'").run()
                    _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: owner)
                    try await sql.raw("UPDATE memberships SET role = 'member' WHERE organization_id = \(bind: org) AND user_id = \(bind: owner)").run()
                    await gate.markLocked()
                    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
                    while !(await gate.released) {
                        guard ContinuousClock.now < deadline else { throw ConcurrencyFailure.deadline }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
            var mutation: Task<ReleaseLifecycleState, any Error>?
            do {
                let deadline = ContinuousClock.now.advanced(by: .seconds(10))
                while !(await gate.locked) {
                    guard ContinuousClock.now < deadline else { throw ConcurrencyFailure.deadline }
                    try await Task.sleep(for: .milliseconds(10))
                }
                mutation = Task {
                    try await FluentReleaseLifecycleStore(database: app.db).setYanked(org: org, caller: owner,
                        scope: "lifecycle", name: "lib", version: "1.0.0", isYanked: true)
                }
                struct Waiting: Decodable { let count: Int }
                var observedWait = false
                let waitDeadline = ContinuousClock.now.advanced(by: .seconds(5))
                while ContinuousClock.now < waitDeadline {
                    let row = try await (app.db as! any SQLDatabase).raw("""
                        SELECT count(*)::int AS count FROM pg_stat_activity
                        WHERE datname = current_database() AND wait_event_type = 'Lock'
                          AND query LIKE '%FROM memberships%'
                        """).first(decoding: Waiting.self)
                    if (row?.count ?? 0) > 0 { observedWait = true; break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                await gate.release()
                try await demotion.value
                let pending = try XCTUnwrap(mutation)
                do { _ = try await pending.value; XCTFail("Demoted owner must not yank") }
                catch ReleaseLifecycleError.notFound {}
                XCTAssertTrue(observedWait, "A real PostgreSQL owner-row lock wait must be observed")
            } catch {
                await gate.release(); _ = try? await demotion.value
                if let mutation { _ = try? await mutation.value }
                throw error
            }
            let release = try await Release.query(on: app.db).first()
            let count = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(release?.isYanked, false); XCTAssertEqual(count, 0)
        }
    }


    func testYankHTTPLogsResponsesAndCompleteAuditRowsDoNotDiscloseSecrets() async throws {
        try await withDB { app, org, _, owner, _ in
            let probe = AuditHTTPSecretProbe(); probe.install(app)
            let ownerRow = try await User.find(owner, on: app.db)
            let actor = try XCTUnwrap(ownerRow); actor.email = AuditHTTPSecretProbe.markedEmail
            try await actor.update(on: app.db)
            try self.installHTTP(app, caller: owner)
            let path = "api/orgs/\(org)/packages/lifecycle/lib/releases/1.0.0"
            for yanked in [true, false] {
                try await app.test(.PATCH, path + AuditHTTPSecretProbe.query, beforeRequest: { req in
                    AuditHTTPSecretProbe.session(&req); try req.content.encode(["isYanked": yanked])
                }, afterResponse: { res async throws in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(try res.content.decode(ReleaseLifecycleState.self).isYanked, yanked)
                })
                try await app.test(.GET, path + AuditHTTPSecretProbe.query, beforeRequest: AuditHTTPSecretProbe.session, afterResponse: { res async in
                    probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .ok)
                })
            }
            try await app.test(.PATCH, path + AuditHTTPSecretProbe.query, beforeRequest: { req in
                req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
                try req.content.encode(["isYanked": true])
            }, afterResponse: { res async in
                probe.record(res.status, headers: res.headers, body: res.body.string); XCTAssertEqual(res.status, .forbidden)
            })
            let audits = try await probe.verify(on: app.db, requestCount: 5, auditCount: 2)
            XCTAssertTrue(audits.contains(owner.uuidString.lowercased()))
            XCTAssertTrue(audits.contains("package.release.yanked")); XCTAssertTrue(audits.contains("package.release.unyanked"))
        }
    }
}
