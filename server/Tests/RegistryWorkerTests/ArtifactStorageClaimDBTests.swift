import Fluent
import FluentPostgresDriver
import Foundation
import RegistryTestSupport
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryWorker
@testable import RegistryCore

final class ArtifactStorageClaimDBTests: XCTestCase {
    private static let key = "acme/tool/1.0.0/source-archive-\(String(repeating: "a", count: 64)).zip"

    static func withDB(
        useTemplate: Bool = false,
        _ body: (Application, RegistryCore.Package) async throws -> Void
    ) async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["RUN_DB_INTEGRATION_TESTS"] == "1", let url = env["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Postgres 통합 테스트 환경 미설정 — 건너뜀.")
        }
        guard useTemplate, let template = env["SWIFTREGISTRY_WORKER_TEST_TEMPLATE"] else {
            try await withFixture(url: url, migrate: true, body)
            return
        }
        guard url.range(of: #"^postgres://swiftregistry:swiftregistry@postgres:5432/swiftregistry_ci_[0-9]+_[0-9]+$"#, options: .regularExpression) != nil,
              template.range(of: #"^swiftregistry_worker_template_[0-9a-f]{16}$"#, options: .regularExpression) != nil else {
            throw FixtureDatabaseError.invalidTemplate
        }
        let name = "swiftregistry_worker_" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        try postgres("createdb", ["--template=" + template, name])
        do {
            try await withFixture(url: "postgres://swiftregistry:swiftregistry@postgres:5432/" + name, migrate: false, body)
        } catch {
            try postgres("dropdb", ["--force", name])
            throw error
        }
        try postgres("dropdb", ["--force", name])
    }

    private enum FixtureDatabaseError: Error { case invalidTemplate, commandFailed }

    private static func postgres(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
        process.arguments = ["--host=postgres", "--username=swiftregistry", "--no-password"] + arguments
        process.environment = ["PGPASSWORD": "swiftregistry"]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw FixtureDatabaseError.commandFailed }
    }

    private static func withFixture(
        url: String,
        migrate: Bool,
        _ body: (Application, RegistryCore.Package) async throws -> Void
    ) async throws {
        let app = try await Application.make(.testing)
        do {
            // Publisher, collector and lock observer need independent PostgreSQL connections.
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 3), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            if migrate {
                try? await app.autoRevert()
                try await app.autoMigrate()
            }
            let org = try Organization(name: "Claim test", slug: "claim-test")
            try await org.create(on: app.db)
            try await OrganizationSubscription(organizationID: org.requireID(), tier: .pro, customerKey: UUID().uuidString,
                currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(2_592_000)).create(on: app.db)
            let scope = PackageScope(organizationID: try org.requireID(), scope: try Scope("acme"))
            try await scope.create(on: app.db)
            let package = RegistryCore.Package(scopeID: try scope.requireID(), name: try PackageName("tool"), visibility: .private)
            try await package.create(on: app.db)
            try await body(app, package)
            if migrate { try await app.autoRevert() }
        } catch {
            if migrate { try? await app.autoRevert() }
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func expire(_ key: String, on db: any Database) async throws {
        let sql = try XCTUnwrap(db as? any SQLDatabase)
        try await sql.raw("UPDATE artifact_storage_claims SET lease_expires_at = clock_timestamp() - INTERVAL '1 second' WHERE storage_key = \(bind: key) AND phase = 'publishing'").run()
    }

    func testConcurrentPublishersHaveOneOwnerAndExcludeCollector() async throws {
        try await Self.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            async let first = claims.beginPublishing(storageKey: Self.key)
            async let second = claims.beginPublishing(storageKey: Self.key)
            let winners = try await [first, second].compactMap(\.self)
            XCTAssertEqual(winners.count, 1)
            let owner = try XCTUnwrap(winners.first)
            let collector = try await claims.beginDeleting(storageKey: Self.key)
            XCTAssertNil(collector)
            try await claims.releasePublishing(owner)
            let next = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNotNil(next)
        }
    }

    func testExpiredPublisherIsFencedAndCannotReleaseSuccessor() async throws {
        try await Self.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let firstValue = try await claims.beginPublishing(storageKey: Self.key)
            let first = try XCTUnwrap(firstValue)
            try await self.expire(Self.key, on: app.db)
            let secondValue = try await claims.beginPublishing(storageKey: Self.key)
            let second = try XCTUnwrap(secondValue)
            XCTAssertNotEqual(first.owner, second.owner)
            do {
                try await claims.withPublishingClaim(first) { _ in XCTFail("Stale publisher entered persistence") }
                XCTFail("Expected stale claim")
            } catch ArtifactStorageClaims.ClaimError.staleClaim {}
            try await claims.releasePublishing(first)
            let blocked = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNil(blocked)
            let result = try await claims.withPublishingClaim(second) { _ in 42 }
            XCTAssertEqual(result, 42)
            let released = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNotNil(released)
        }
    }

    func testDeletingClaimNeverExpiresAndPublishingCleanupCannotReleaseIt() async throws {
        try await Self.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let value = try await claims.beginDeleting(storageKey: Self.key)
            let deletion = try XCTUnwrap(value)
            try await claims.releasePublishing(deletion)
            let publisher = try await claims.beginPublishing(storageKey: Self.key)
            let collector = try await claims.beginDeleting(storageKey: Self.key)
            XCTAssertNil(publisher)
            XCTAssertNil(collector)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let row = try await sql.raw("SELECT lease_expires_at IS NULL AS durable FROM artifact_storage_claims WHERE storage_key = \(bind: Self.key)").first()
            XCTAssertEqual(try row?.decode(column: "durable", as: Bool.self), true)
            try await claims.recordDeletionIntent(deletion, versionID: "fixture-version")
            try await claims.finishDeleting(deletion, versionID: "fixture-version")
            let next = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNotNil(next)
        }
    }

    func testDeletionReceiptRequiresMatchingDurableIntentWithoutRawVersion() async throws {
        try await Self.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let value = try await claims.beginDeleting(storageKey: Self.key)
            let claim = try XCTUnwrap(value)
            let version = "opaque-version-canary"
            do { try await claims.finishDeleting(claim, versionID: version); XCTFail("Receipt without intent accepted") }
            catch ArtifactStorageClaims.ClaimError.staleClaim {}
            try await claims.recordDeletionIntent(claim, versionID: version)
            let intent = try await AuditEvent.find(claim.owner, on: app.db)
            XCTAssertEqual(intent?.outcome, .requested)
            XCTAssertTrue(intent?.detail?.contains("8a01d79ceff10d340751e6202ea8afb3fd6924f468aedf77df310a0960373460") == true)
            do { try await claims.finishDeleting(claim, versionID: "other-version"); XCTFail("Wrong-version receipt accepted") }
            catch ArtifactStorageClaims.ClaimError.staleClaim {}
            let blocked = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNil(blocked)
            try await claims.finishDeleting(claim, versionID: version)
            let rows = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue(rows.allSatisfy { $0.detail?.contains(claim.owner.uuidString.lowercased()) == true })
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let raw = try await sql.raw("SELECT row_to_json(audit_events)::text AS payload FROM audit_events").all()
            let payload = try raw.map { try $0.decode(column: "payload", as: String.self) }.joined()
            XCTAssertFalse(payload.contains(version))
        }
    }

    func testUnsentDeletionCleanupPreservesPublisherAndSuccessorClaims() async throws {
        try await Self.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let publishing = try await claims.beginPublishing(storageKey: Self.key)
            try await claims.abandonDeletingBeforeRequest(try XCTUnwrap(publishing))
            let blocked = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNil(blocked, "Deleting cleanup must not remove a publishing claim")
            try await claims.releasePublishing(try XCTUnwrap(publishing))
            let first = try await claims.beginDeleting(storageKey: Self.key)
            try await claims.abandonDeletingBeforeRequest(try XCTUnwrap(first))
            let successor = try await claims.beginDeleting(storageKey: Self.key)
            XCTAssertNotNil(successor)
            try await claims.abandonDeletingBeforeRequest(try XCTUnwrap(first))
            let stillBlocked = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNil(stillBlocked, "Old cleanup must not remove its successor")
            try await claims.abandonDeletingBeforeRequest(try XCTUnwrap(successor))
            let next = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNotNil(next)
            try await claims.releasePublishing(try XCTUnwrap(next))
        }
    }

    func testReferencedObjectIsNotClaimedAndPersistenceRollbackKeepsLease() async throws {
        try await Self.withDB { app, package in
            let claims = try ArtifactStorageClaims(database: app.db)
            let value = try await claims.beginPublishing(storageKey: Self.key)
            let publication = try XCTUnwrap(value)
            enum Rollback: Error { case expected }
            do {
                try await claims.withPublishingClaim(publication) { _ in throw Rollback.expected }
                XCTFail("Expected rollback")
            } catch Rollback.expected {}
            let packageID = try package.requireID()
            try await claims.withPublishingClaim(publication) { tx in
                let release = Release(packageID: packageID, version: try SemanticVersion("1.0.0"))
                try await release.create(on: tx)
                try await Artifact(releaseID: release.requireID(), kind: .sourceArchive,
                                   checksum: String(repeating: "a", count: 64), byteSize: 1, storageKey: Self.key).create(on: tx)
            }
            let deletion = try await claims.beginDeleting(storageKey: Self.key)
            XCTAssertNil(deletion)
            let count = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }

    func testNonCanonicalKeysAreRejectedBeforeClaiming() async throws {
        try await Self.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            for key in ["../source-archive.zip", "acme/tool/1.0.0/source-archive-aaaa.zip"] {
                do { _ = try await claims.beginPublishing(storageKey: key); XCTFail("Expected invalid key") }
                catch ArtifactStorageClaims.ClaimError.invalidKey {}
                do { _ = try await claims.beginDeleting(storageKey: key); XCTFail("Expected invalid key") }
                catch ArtifactStorageClaims.ClaimError.invalidKey {}
            }
        }
    }

    func testMigrationCanResumePartialDDLAndRepeatedRevert() async throws {
        try await Self.withDB { app, _ in
            let migration = CreateArtifactStorageClaims()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let claims = try ArtifactStorageClaims(database: app.db)
            let original = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNotNil(original)
            try await migration.prepare(on: app.db)
            let preserved = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNil(preserved, "Prepare must preserve existing claims")
            try await sql.raw("DROP INDEX artifacts_storage_key_idx").run()
            try await migration.prepare(on: app.db)
            try await sql.raw("DROP TABLE artifact_storage_claims").run()
            try await migration.prepare(on: app.db)
            try await migration.revert(on: app.db)
            try await migration.revert(on: app.db)
            try await migration.prepare(on: app.db)
            try await migration.prepare(on: app.db)
            let next = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNotNil(next)
        }
    }

    func testCollectorFencesExpiredPublisherAndDoesNotAdmitNestedTransactions() async throws {
        try await Self.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let value = try await claims.beginPublishing(storageKey: Self.key)
            let publication = try XCTUnwrap(value)
            try await self.expire(Self.key, on: app.db)
            let deletion = try await claims.beginDeleting(storageKey: Self.key)
            XCTAssertNotNil(deletion)
            do {
                try await claims.withPublishingClaim(publication) { _ in XCTFail("Collector did not fence publisher") }
                XCTFail("Expected stale publisher")
            } catch ArtifactStorageClaims.ClaimError.staleClaim {}
            try await claims.releasePublishing(publication)
            let blocked = try await claims.beginPublishing(storageKey: Self.key)
            XCTAssertNil(blocked)
            try await app.db.transaction { tx in
                do { _ = try ArtifactStorageClaims(database: tx); XCTFail("Claim could escape an uncommitted transaction") }
                catch ArtifactStorageClaims.ClaimError.nestedTransaction {}
            }
        }
    }

    func testCollectorWaitsForPersistenceThenSeesCommittedReference() async throws {
        try await Self.withDB { app, package in
            let claims = try ArtifactStorageClaims(database: app.db)
            let value = try await claims.beginPublishing(storageKey: Self.key)
            let publication = try XCTUnwrap(value)
            let entered = ClaimTestGate(), release = ClaimTestGate()
            let packageID = try package.requireID()
            let publisher = Task {
                do {
                    try await claims.withPublishingClaim(publication) { tx in
                        let releaseRow = Release(packageID: packageID, version: try SemanticVersion("1.0.0"))
                        try await releaseRow.create(on: tx)
                        try await Artifact(releaseID: releaseRow.requireID(), kind: .sourceArchive,
                                           checksum: String(repeating: "a", count: 64), byteSize: 1, storageKey: Self.key).create(on: tx)
                        await entered.open()
                        await release.wait()
                    }
                } catch { await entered.open(); throw error }
            }
            await entered.wait()
            let collector = Task { try await claims.beginDeleting(storageKey: Self.key) }
            do {
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                let deadline = ContinuousClock.now + .seconds(5)
                var observedLock = false
                repeat {
                    let row = try await sql.raw("""
                        SELECT EXISTS (
                            SELECT 1 FROM pg_stat_activity
                            WHERE datname = current_database() AND pid <> pg_backend_pid()
                              AND wait_event_type = 'Lock' AND query LIKE '%INSERT INTO artifact_storage_claims%'
                        ) AS waiting
                        """).first()
                    observedLock = try row?.decode(column: "waiting", as: Bool.self) == true
                    if !observedLock { await Task.yield() }
                } while !observedLock && ContinuousClock.now < deadline
                XCTAssertTrue(observedLock, "Collector must wait for the actual publisher transaction row lock")
            } catch {
                await release.open()
                _ = try? await publisher.value
                _ = try? await collector.value
                throw error
            }
            await release.open()
            try await publisher.value
            let deletion = try await collector.value
            XCTAssertNil(deletion)
            let count = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(count, 1)
        }
    }
}

private actor ClaimTestGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}
