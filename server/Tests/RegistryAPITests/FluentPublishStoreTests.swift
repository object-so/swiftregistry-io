import XCTVapor
import Fluent
import FluentPostgresDriver
import SQLKit
@testable import RegistryAPI
@testable import RegistryCore

/// ``FluentPublishStore``의 **Postgres 통합** 테스트. CI엔 DB가 없으므로 `RUN_DB_INTEGRATION_TESTS=1` +
/// `DATABASE_URL`이 없으면 `XCTSkip`한다(S3ArtifactStoreTests와 동일 게이트). 로컬에서
/// `docker compose up -d postgres` 후 `RUN_DB_INTEGRATION_TESTS=1 DATABASE_URL=postgres://… swift test`로 실행한다.
final class FluentPublishStoreTests: XCTestCase {
    private func withDB(releaseBarrier: ReleaseInsertBarrier? = nil, _ body: (Application, FluentPublishStore) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("RUN_DB_INTEGRATION_TESTS != 1 — Postgres 통합 테스트 건너뜀.")
        }
        guard let dbURL = ProcessInfo.processInfo.environment["DATABASE_URL"], !dbURL.isEmpty else {
            throw XCTSkip("DATABASE_URL 미설정 — Postgres 통합 테스트 건너뜀(CI엔 DB 없음).")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: dbURL),
                                        maxConnectionsPerEventLoop: 3), as: .psql)
            // 불변식 미들웨어(Configure와 동일) — 통합 경계에서 동일하게 강제.
            app.databases.middleware.use(ReleaseMiddleware(), on: .psql)
            app.databases.middleware.use(ImmutableModelMiddleware<Artifact>(allowDelete: false), on: .psql)
            app.databases.middleware.use(ManifestDocumentMiddleware(), on: .psql)
            app.databases.middleware.use(ImmutableModelMiddleware<ManifestDocument>(allowDelete: false), on: .psql)
            app.databases.middleware.use(ImmutableModelMiddleware<AuditEvent>(allowDelete: false), on: .psql)
            if let releaseBarrier {
                app.databases.middleware.use(SynchronizeReleaseInsert(barrier: releaseBarrier), on: .psql)
            }
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try? await app.autoRevert()   // 깨끗한 스키마에서 시작.
            try await app.autoMigrate()
            try await body(app, FluentPublishStore(database: app.db))
        } catch {
            try? await app.autoRevert()
            try? await app.asyncShutdown()
            throw error
        }
        try? await app.autoRevert()
        try await app.asyncShutdown()
    }

    private func seedOrganization(_ app: Application, slug: String = "acme-org") async throws -> UUID {
        let organization = try Organization(name: "Acme", slug: slug)
        try await organization.create(on: app.db)
        try await OrganizationSubscription(organizationID: organization.requireID(), tier: .pro, customerKey: UUID().uuidString,
            currentPeriodStart: Date(), currentPeriodEnd: Date().addingTimeInterval(2_592_000)).create(on: app.db)
        let orgID = try organization.requireID()
        let user = User(email: "\(slug)@fixture.invalid", name: "Publisher")
        try await user.create(on: app.db)
        try await Membership(userID: user.requireID(), organizationID: orgID, role: .owner).create(on: app.db)
        let token = try Token(organizationID: orgID, userID: user.requireID(), name: "ci",
                              tokenHash: TokenHasher(pepper: "fixture-publish").generate().hash, scopes: [.write])
        try await token.create(on: app.db)
        // Publishing now requires an explicitly created package and credential cap.
        if try await PackageScope.query(on: app.db).filter(\.$name == "acme").first() == nil {
            let scope = PackageScope(organizationID: orgID, scope: try Scope("acme"))
            try await scope.create(on: app.db)
            let package = Package(scopeID: try scope.requireID(), name: try PackageName("tool"))
            try await package.create(on: app.db)
            try await TokenPackageAccess(organizationID: orgID, scopeID: scope.requireID(),
                                         packageID: package.requireID(), tokenID: token.requireID(), permission: .publish).create(on: app.db)
        }
        return orgID
    }

    private func identity(_ app: Application, organizationID: UUID?, organizationLabel: String? = nil) async throws -> PublishIdentity {
        guard let organizationID else { return PublishIdentity(scopes: [.write]) }
        let row = try await Token.query(on: app.db).filter(\.$organization.$id == organizationID).first()
        let token = try XCTUnwrap(row)
        return PublishIdentity(tokenID: try token.requireID(), userID: token.$user.id, organizationID: organizationID,
                               actorLabel: "ci", organizationLabel: organizationLabel, scopes: [.write])
    }

    private func coordinates(scope: String = "acme", name: String = "tool", version: String = "1.0.0") throws -> PublishCoordinates {
        PublishCoordinates(scope: try Scope(scope), name: try PackageName(name), version: try SemanticVersion(version))
    }

    private func makeInput(_ app: Application, organizationID: UUID?, organizationLabel: String?, version: String = "1.0.0",
                           scope: String = "acme", name: String = "tool") async throws -> PublishInput {
        let coordinates = PublishCoordinates(scope: try Scope(scope), name: try PackageName(name),
                                             version: try SemanticVersion(version))
        let identity = try await identity(app, organizationID: organizationID, organizationLabel: organizationLabel)
        let manifests = ExtractedPackage(
            defaultManifest: ExtractedManifest(filename: "Package.swift",
                                               content: "// swift-tools-version:5.9\nlet x = 1\n",
                                               swiftToolsVersion: nil, isDefault: true),
            versionedManifests: [])
        let checksum = String(repeating: "a", count: 64)
        return PublishInput(coordinates: coordinates, identity: identity, checksum: checksum,
                            byteSize: 100, storageKey: PublishController.storageKey(coordinates, checksum: checksum),
                            manifests: manifests)
    }

    func testPublishPersistsFullGraph() async throws {
        try await withDB { app, store in
            let orgID = try await self.seedOrganization(app)
            try await store.publish(try await self.makeInput(app, organizationID: orgID, organizationLabel: "acme-org"), storingArchive: {})

            let scope = try await PackageScope.query(on: app.db).filter(\.$name == "acme").first()
            XCTAssertNotNil(scope)
            let package = try await Package.query(on: app.db).filter(\.$name == "tool").first()
            XCTAssertNotNil(package)
            let release = try await Release.query(on: app.db).filter(\.$version == "1.0.0").first()
            XCTAssertNotNil(release)
            let artifact = try await Artifact.query(on: app.db).all()
            XCTAssertEqual(artifact.count, 1)
            XCTAssertEqual(artifact.first?.kind, .sourceArchive)
            let manifests = try await ManifestDocument.query(on: app.db).all()
            XCTAssertEqual(manifests.count, 1)
            XCTAssertEqual(manifests.first?.isDefault, true)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish").all()
            XCTAssertEqual(audits.count, 1)
            XCTAssertEqual(audits.first?.subject, "acme/tool@1.0.0")
            XCTAssertEqual(audits.first?.outcome, .success)
            // 감사 이벤트는 테넌트로 귀속 가능해야 한다 — org FK + label이 보존된다(토큰 라벨 부재와 무관).
            XCTAssertEqual(audits.first?.$organization.id, orgID)
            XCTAssertEqual(audits.first?.organizationLabel, "acme-org")
            XCTAssertEqual(audits.first?.actorLabel, "ci")
            let actor = try await self.identity(app, organizationID: orgID)
            XCTAssertEqual(audits.first?.$actor.id, actor.userID)
            XCTAssertNil(audits.first?.detail, "Unsigned publish has no fabricated signer detail")
            XCTAssertNotNil(audits.first?.createdAt)
        }
    }

    func testReleaseMetadataMigrationPreservesLegacyNullAndReverts() async throws {
        try await withDB { app, store in
            let orgID = try await self.seedOrganization(app)
            try await store.publish(try await self.makeInput(app, organizationID: orgID, organizationLabel: "acme-org"), storingArchive: {})
            guard let sql = app.db as? any SQLDatabase else { return XCTFail("PostgreSQL required") }
            // 컬럼 추가 전의 릴리스를 재현하고 다시 마이그레이션한다.
            let migration = AddReleaseMetadata()
            try await migration.revert(on: app.db)
            struct ColumnCount: Decodable { let count: Int }
            let absent = try await sql.raw("""
                SELECT count(*)::int AS count FROM information_schema.columns
                WHERE table_schema = current_schema() AND table_name = 'releases'
                    AND column_name IN ('metadata', 'metadata_raw')
                """).first(decoding: ColumnCount.self)
            XCTAssertEqual(absent?.count, 0)
            try await migration.prepare(on: app.db)
            struct State: Decodable { let empty: Bool; let kind: String }
            let state = try await sql.raw("""
                SELECT metadata IS NULL AND metadata_raw IS NULL AS empty,
                    pg_typeof(metadata)::text AS kind FROM releases
                """).first(decoding: State.self)
            XCTAssertEqual(state?.empty, true)
            XCTAssertEqual(state?.kind, "jsonb")
            let releaseCount = try await Release.query(on: app.db).count()
            XCTAssertEqual(releaseCount, 1)
        }
    }

    func testDuplicateVersionThrows() async throws {
        try await withDB { app, store in
            let orgID = try await self.seedOrganization(app)
            try await store.publish(try await self.makeInput(app, organizationID: orgID, organizationLabel: "acme-org"), storingArchive: {})
            // reserve가 기존 버전을 감지한다(소유 조직으로 인가 통과 후 중복 감지).
            await XCTAssertThrowsErrorAsync(try await store.reserve(self.coordinates(), identity: try await self.identity(app, organizationID: orgID))) { error in
                XCTAssertEqual(error as? PublishStoreError, .duplicateVersion)
            }
            // 같은 버전 재발행 → duplicateVersion(23505 게이트).
            await XCTAssertThrowsErrorAsync(try await store.publish(try await self.makeInput(app, organizationID: orgID, organizationLabel: "acme-org"), storingArchive: {})) { error in
                XCTAssertEqual(error as? PublishStoreError, .duplicateVersion)
            }
        }
    }

    private actor ReleaseInsertBarrier {
        enum Failure: Error, Equatable { case secondInsertDidNotArrive }

        private let waitTimeout: Duration
        private var waiting: CheckedContinuation<Void, any Error>?
        private var deadline: Task<Void, Never>?
        private var cancelled = false
        private(set) var arrivals = 0

        init(waitTimeout: Duration = .seconds(5)) {
            self.waitTimeout = waitTimeout
        }

        func arrive() async throws {
            try Task.checkCancellation()
            if cancelled { throw CancellationError() }
            arrivals += 1
            if arrivals == 2 {
                deadline?.cancel()
                deadline = nil
                waiting?.resume()
                waiting = nil
                return
            }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { waiting = $0
                    // Report a missing second insert instead of leaving the CI process suspended.
                    deadline = Task {
                        do { try await Task.sleep(for: waitTimeout) }
                        catch { return }
                        expire()
                    }
                }
            } onCancel: {
                Task { await self.cancel() }
            }
        }

        private func expire() {
            guard let waiting else { return }
            self.waiting = nil
            deadline = nil
            cancelled = true
            waiting.resume(throwing: Failure.secondInsertDidNotArrive)
        }

        func cancel() {
            deadline?.cancel()
            deadline = nil
            cancelled = true
            waiting?.resume(throwing: CancellationError())
            waiting = nil
        }
    }

    private struct SynchronizeReleaseInsert: AsyncModelMiddleware {
        let barrier: ReleaseInsertBarrier

        func create(model: Release, on db: any Database, next: any AnyAsyncModelResponder) async throws {
            if model.version == "2.0.0" { try await barrier.arrive() }
            try await next.create(model, on: db)
        }
    }

    func testReleaseInsertBarrierStopsIfSecondInsertNeverArrives() async {
        let barrier = ReleaseInsertBarrier(waitTimeout: .milliseconds(1))
        let completed = expectation(description: "A single insert must leave the barrier")
        let waiter = Task {
            do {
                try await barrier.arrive()
                XCTFail("A lone writer passed the two-writer barrier")
            } catch {
                XCTAssertEqual(error as? ReleaseInsertBarrier.Failure, .secondInsertDidNotArrive)
            }
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 10)
        await barrier.cancel()
        await waiter.value
    }

    func testConcurrentDifferentContentPublishCommitsOneGraph() async throws {
        try await withDB { app, store in
            let orgID = try await self.seedOrganization(app)
            let original = try await self.makeInput(app, organizationID: orgID, organizationLabel: "acme-org")
            try await store.publish(original, storingArchive: {})
            let first = try await self.makeInput(app, organizationID: orgID, organizationLabel: "acme-org", version: "2.0.0")
            let checksum = String(repeating: "b", count: 64)
            let second = PublishInput(coordinates: first.coordinates, identity: first.identity, checksum: checksum,
                                      byteSize: 200, storageKey: "acme/tool/2.0.0/source-archive-\(checksum).zip",
                                      manifests: first.manifests)
            // Both requests pass the pre-upload check before either reaches the unique-version transaction.
            try await store.reserve(first.coordinates, identity: first.identity)
            try await store.reserve(second.coordinates, identity: second.identity)
            let successes = try await withThrowingTaskGroup(of: Bool.self) { group in
                for input in [first, second] {
                    group.addTask {
                        do {
                            _ = try await store.publish(input, storingArchive: {})
                            return true
                        } catch {
                            if error as? PublishStoreError == .duplicateVersion { return false }
                            throw error
                        }
                    }
                }
                var count = 0
                for try await success in group where success { count += 1 }
                return count
            }
            XCTAssertEqual(successes, 1)
            let releases = try await Release.query(on: app.db).filter(\.$version == "2.0.0").all()
            XCTAssertEqual(releases.count, 1)
            let release = try XCTUnwrap(releases.first)
            let artifacts = try await Artifact.query(on: app.db).filter(\.$release.$id == release.requireID()).all()
            XCTAssertEqual(artifacts.count, 1)
            let artifact = try XCTUnwrap(artifacts.first)
            XCTAssertTrue([first.checksum, second.checksum].contains(artifact.checksum))
            XCTAssertEqual(artifact.storageKey, "acme/tool/2.0.0/source-archive-\(artifact.checksum).zip")
            XCTAssertEqual(artifact.byteSize, artifact.checksum == first.checksum ? first.byteSize : second.byteSize)
            let audits = try await AuditEvent.query(on: app.db).filter(\.$action == "package.publish")
                .filter(\.$subject == "acme/tool@2.0.0").count()
            XCTAssertEqual(audits, 1)
        }
    }

    func testOrganizationRequiredForNewScope() async throws {
        try await withDB { app, store in
            await XCTAssertThrowsErrorAsync(try await store.publish(try await self.makeInput(app, organizationID: nil, organizationLabel: nil), storingArchive: {})) { error in
                XCTAssertEqual(error as? PublishStoreError, .organizationRequired)
            }
            let scope = try await PackageScope.query(on: app.db).filter(\.$name == "acme").first()
            XCTAssertNil(scope)   // 롤백 — 아무것도 영속되지 않음.
        }
    }

    func testScopeForbiddenForWrongOrg() async throws {
        try await withDB { app, store in
            let orgA = try await self.seedOrganization(app, slug: "org-a")
            try await store.publish(try await self.makeInput(app, organizationID: orgA, organizationLabel: "org-a"), storingArchive: {})
            // 다른 조직(B)이 같은 scope에 발행 시도 → scopeForbidden.
            let orgB = try await self.seedOrganization(app, slug: "org-b")
            await XCTAssertThrowsErrorAsync(try await store.publish(try await self.makeInput(app, organizationID: orgB, organizationLabel: "org-b", version: "2.0.0"), storingArchive: {})) { error in
                XCTAssertEqual(error as? PublishStoreError, .scopeForbidden)
            }
        }
    }

    func testReserveIsSideEffectFree() async throws {
        try await withDB { app, store in
            let orgID = try await self.seedOrganization(app)
            let scopesBefore = try await PackageScope.query(on: app.db).count()
            let packagesBefore = try await Package.query(on: app.db).count()
            try await store.reserve(self.coordinates(), identity: try await self.identity(app, organizationID: orgID))
            let scopesAfter = try await PackageScope.query(on: app.db).count()
            let packagesAfter = try await Package.query(on: app.db).count()
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(scopesAfter, scopesBefore)
            XCTAssertEqual(packagesAfter, packagesBefore)
            XCTAssertEqual(releases, 0)
        }
    }

    func testCollectorClaimRejectsPublishBeforeObjectStorage() async throws {
        try await withDB { app, store in
            let org = try await self.seedOrganization(app)
            let input = try await self.makeInput(app, organizationID: org, organizationLabel: "acme-org")
            let claims = try ArtifactStorageClaims(database: app.db)
            let deletion = try await claims.beginDeleting(storageKey: input.storageKey)
            XCTAssertNotNil(deletion)
            await XCTAssertThrowsErrorAsync(try await store.publish(input, storingArchive: {
                XCTFail("Collector-owned key must not reach object storage")
            })) { error in XCTAssertEqual(error as? PublishStoreError, .artifactBusy) }
            let count = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(count, 0)
            XCTAssertEqual(PublishController.problem(for: .artifactBusy, instance: "/publish").status, 409)
        }
    }

    func testLostLeaseAfterUploadCannotCommitOrReleaseCollector() async throws {
        try await withDB { app, store in
            let org = try await self.seedOrganization(app)
            let input = try await self.makeInput(app, organizationID: org, organizationLabel: "acme-org")
            let claims = try ArtifactStorageClaims(database: app.db)
            await XCTAssertThrowsErrorAsync(try await store.publish(input, storingArchive: {
                let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                try await sql.raw("UPDATE artifact_storage_claims SET lease_expires_at = clock_timestamp() - INTERVAL '1 second' WHERE storage_key = \(bind: input.storageKey) AND phase = 'publishing'").run()
                let deletion = try await claims.beginDeleting(storageKey: input.storageKey)
                XCTAssertNotNil(deletion)
            })) { error in XCTAssertEqual(error as? PublishStoreError, .artifactBusy) }
            let artifacts = try await Artifact.query(on: app.db).count()
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(artifacts, 0)
            XCTAssertEqual(releases, 0)
            let blocked = try await claims.beginPublishing(storageKey: input.storageKey)
            XCTAssertNil(blocked, "Failed publisher cleanup must retain collector's durable claim")
        }
    }

    func testAmbiguousUploadFailureRetainsClaimUntilLeaseExpires() async throws {
        try await assertUploadFailureRetainsClaim(cancelled: false)
    }

    func testCancelledUploadRetainsClaimUntilLeaseExpires() async throws {
        try await assertUploadFailureRetainsClaim(cancelled: true)
    }

    private func assertUploadFailureRetainsClaim(cancelled: Bool) async throws {
        try await withDB { app, store in
            let org = try await self.seedOrganization(app)
            let input = try await self.makeInput(app, organizationID: org, organizationLabel: "acme-org")
            enum UploadFailure: Error { case expected }
            let operation = Task {
                try await store.publish(input, storingArchive: {
                    let sql = try XCTUnwrap(app.db as? any SQLDatabase)
                    let row = try await sql.raw("SELECT phase FROM artifact_storage_claims WHERE storage_key = \(bind: input.storageKey)").first()
                    XCTAssertEqual(try row?.decode(column: "phase", as: String.self), "publishing")
                    if cancelled {
                        withUnsafeCurrentTask { $0?.cancel() }
                        try Task.checkCancellation()
                    }
                    throw UploadFailure.expected
                })
            }
            do { _ = try await operation.value; XCTFail("Expected upload failure") }
            catch UploadFailure.expected { XCTAssertFalse(cancelled) }
            catch is CancellationError { XCTAssertTrue(cancelled) }
            let claims = try ArtifactStorageClaims(database: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let row = try await sql.raw("SELECT phase, lease_expires_at > clock_timestamp() AS leased FROM artifact_storage_claims WHERE storage_key = \(bind: input.storageKey)").first()
            XCTAssertEqual(try row?.decode(column: "phase", as: String.self), "publishing")
            XCTAssertEqual(try row?.decode(column: "leased", as: Bool.self), true)
            let deletion = try await claims.beginDeleting(storageKey: input.storageKey)
            XCTAssertNil(deletion, "An ambiguous upload may still be writing the object")
            if let deletion { try await claims.abandonDeletingBeforeRequest(deletion) }
            let publication = try await claims.beginPublishing(storageKey: input.storageKey)
            XCTAssertNil(publication, "The original publisher retains its lease after error/cancellation")
            if let publication { try await claims.releasePublishing(publication) }
            try await sql.raw("UPDATE artifact_storage_claims SET lease_expires_at = clock_timestamp() - INTERVAL '1 second' WHERE storage_key = \(bind: input.storageKey) AND phase = 'publishing'").run()
            let expired = try await claims.beginDeleting(storageKey: input.storageKey)
            XCTAssertNotNil(expired)
            if let expired { try await claims.abandonDeletingBeforeRequest(expired) }
            let count = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(count, 0)
        }
    }

    func testReserveScopeForbiddenForWrongOrg() async throws {
        try await withDB { app, store in
            let orgA = try await self.seedOrganization(app, slug: "org-a")
            try await store.publish(try await self.makeInput(app, organizationID: orgA, organizationLabel: "org-a"), storingArchive: {})
            // 다른 조직(B)으로 reserve → 인가 단계에서 scopeForbidden(put 이전).
            let orgB = try await self.seedOrganization(app, slug: "org-b")
            await XCTAssertThrowsErrorAsync(try await store.reserve(self.coordinates(version: "2.0.0"), identity: try await self.identity(app, organizationID: orgB))) { error in
                XCTAssertEqual(error as? PublishStoreError, .scopeForbidden)
            }
        }
    }
}
