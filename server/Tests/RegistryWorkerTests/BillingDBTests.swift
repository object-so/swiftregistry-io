import Fluent
import Foundation
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

final class BillingDBTests: XCTestCase {
    // 기존 withDB가 RUN_DB_INTEGRATION_TESTS와 일회용 스키마를 관리한다.
    private func withDB(_ body: (Application, RegistryCore.Package) async throws -> Void) async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let scope = try await package.$scope.get(on: app.db)
            let owner = User(email: "billing-owner@fixture.invalid", name: "Billing owner")
            try await owner.create(on: app.db)
            try await Membership(userID: owner.requireID(), organizationID: scope.$organization.id, role: .owner).create(on: app.db)
            try await body(app, package)
        }
    }

    private func artifact(_ app: Application, package: RegistryCore.Package, bytes: Int = 123) async throws -> Artifact {
        let release = Release(packageID: try package.requireID(), version: try SemanticVersion("1.0.0"))
        try await release.create(on: app.db)
        let artifact = try Artifact(releaseID: release.requireID(), kind: .sourceArchive,
            checksum: String(repeating: "a", count: 64), byteSize: bytes,
            storageKey: "acme/tool/1.0.0/source-archive-\(String(repeating: "a", count: 64)).zip")
        try await artifact.create(on: app.db)
        return artifact
    }

    func testDownloadSpoolResumesAfterRotationAndRejectsMissingUnconsumedFile() async throws {
        try await withDB { app, package in
            let artifact = try await self.artifact(app, package: package)
            let reference = UUID()
            let now = Date()
            let bindings = FluentDownloadTransferReferenceStore(database: app.db)
            try await bindings.bind(.init(id: reference, source: .signed, maximumBytes: 123, issuedAt: now), storageKey: artifact.storageKey)
            func log() throws -> Data {
                try JSONSerialization.data(withJSONObject: [
                    "transfer_event": UUID().uuidString, "transfer_reference": reference.uuidString,
                    "transfer_source": "signed", "status": 206, "size": 12,
                    "request": ["method": "GET"], "ts": now.addingTimeInterval(1).timeIntervalSince1970,
                ])
            }

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            let current = dir.appendingPathComponent("deliveries.log")
            let rotated = dir.appendingPathComponent("deliveries-2026-12-06T00-00-00.000-size.log")
            let spool = DownloadDeliverySpool(directory: dir)
            let second = try log()

            try (log() + Data([10]) + second.prefix(8)).write(to: current)
            let first = try await spool.collect(on: app.db)
            XCTAssertEqual(first, .advanced)
            let partial = try await spool.collect(on: app.db)
            XCTAssertEqual(partial, .waitingForCompleteLine)
            let writer = try FileHandle(forWritingTo: current)
            try writer.seekToEnd()
            try writer.write(contentsOf: second.dropFirst(8) + Data([10]))
            try writer.close()
            try FileManager.default.moveItem(at: current, to: rotated)
            try (log() + Data([10])).write(to: current)

            let remainder = try await spool.collect(on: app.db)
            XCTAssertEqual(remainder, .advanced)
            let resumed = try await spool.collect(on: app.db)
            XCTAssertEqual(resumed, .advanced)
            let replay = try await spool.collect(on: app.db)
            XCTAssertEqual(replay, .caughtUp)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let count = try await sql.raw("SELECT COUNT(*)::int AS count FROM download_delivery_events").first()
            XCTAssertEqual(try count?.decode(column: "count", as: Int.self), 3)

            let replacement = dir.appendingPathComponent("replacement")
            try Data().write(to: replacement)
            try FileManager.default.removeItem(at: current)
            do {
                _ = try await spool.collect(on: app.db)
                XCTFail("missing active spool file must be reported")
            } catch DownloadDeliverySpool.SpoolError.missingActiveFile {}
            try FileManager.default.moveItem(at: replacement, to: current)
            do {
                _ = try await spool.collect(on: app.db)
                XCTFail("missing checkpoint segment must be reported even after replacement")
            } catch DownloadDeliverySpool.SpoolError.missingCheckpoint {}
        }
    }

    func testMeasuredBillingCutoverRequiresFreshSpoolAndBothDeliveryPaths() async throws {
        struct RollBackFixture: Error {}
        try await withDB { app, package in
            let artifact = try await self.artifact(app, package: package)
            let at = FluentTransferLedger.bucketStart(Date()).addingTimeInterval(1200)
            let since = Date().addingTimeInterval(-60)
            let publicID = UUID()
            let signedID = UUID()
            let signedEventID = UUID()

            do {
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    let cutover = DownloadBillingCutover(database: tx)
                    let empty = try await cutover.readiness(verifiedSince: since)
                    XCTAssertFalse(empty.ready)
                    try await sql.raw("""
                        INSERT INTO download_delivery_spool_checkpoint (device, inode, byte_offset, drained_at)
                        VALUES ('fixture','fixture',0,clock_timestamp() - interval '121 seconds')
                        """).run()
                    let stale = try await cutover.readiness(verifiedSince: since.addingTimeInterval(-120))
                    XCTAssertFalse(stale.caughtUp)
                    try await sql.raw("UPDATE download_delivery_spool_checkpoint SET drained_at = clock_timestamp()").run()
                    let bindings = FluentDownloadTransferReferenceStore(database: tx)
                    let issuedAt = since.addingTimeInterval(1)
                    try await bindings.bind(.init(id: publicID, source: .registry, maximumBytes: 2, issuedAt: issuedAt),
                                            storageKey: artifact.storageKey)
                    try await bindings.bind(.init(id: signedID, source: .signed, maximumBytes: 123, issuedAt: issuedAt),
                                            storageKey: artifact.storageKey)
                    try await sql.raw("""
                        INSERT INTO download_delivery_events(id, reference_id, status, bytes, observed_at)
                        VALUES (\(bind: publicID), \(bind: publicID), 206, 2, clock_timestamp())
                        """).run()
                    let publicOnly = try await cutover.readiness(verifiedSince: since)
                    XCTAssertTrue(publicOnly.publicDelivery)
                    XCTAssertFalse(publicOnly.signedDelivery)
                    do {
                        try await cutover.schedule(at: at, verifiedSince: since)
                        XCTFail("missing signed smoke evidence must prevent the cutover")
                    } catch DownloadBillingCutover.Rejection.incompleteEvidence {}
                    try await sql.raw("""
                        INSERT INTO download_delivery_events(id, reference_id, status, bytes, observed_at)
                        VALUES (\(bind: signedEventID), \(bind: signedID), 200, 123, clock_timestamp())
                        """).run()
                    let ready = try await cutover.readiness(verifiedSince: since)
                    XCTAssertTrue(ready.ready)
                    try await cutover.schedule(at: at, verifiedSince: since)
                    let scheduled = try await cutover.readiness(verifiedSince: since)
                    XCTAssertEqual(scheduled.scheduledAt, at)
                    throw RollBackFixture()
                }
                XCTFail("fixture transaction must not commit")
            } catch is RollBackFixture {}
        }
    }

    func testUsageBillingRequiresDrainedSpoolOnlyAfterMeasuredCutover() async throws {
        struct RollBackFixture: Error {}
        try await withDB { app, _ in
            let before = Date()
            let cutover = FluentTransferLedger.bucketStart(before).addingTimeInterval(1200)
            let legacy = try await DownloadDeliverySpool.automaticUsageBillingAllowed(afterDrainingSpool: false, on: app.db, at: before)
            XCTAssertTrue(legacy)
            do {
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    try await sql.raw("INSERT INTO download_transfer_billing_cutover (effective_at) VALUES (\(bind: cutover))").run()
                    let beforeCutover = try await DownloadDeliverySpool.automaticUsageBillingAllowed(afterDrainingSpool: false, on: tx, at: before)
                    let atCutover = try await DownloadDeliverySpool.automaticUsageBillingAllowed(afterDrainingSpool: false, on: tx, at: cutover)
                    let caughtUp = try await DownloadDeliverySpool.automaticUsageBillingAllowed(afterDrainingSpool: true, on: tx, at: cutover)
                    XCTAssertTrue(beforeCutover)
                    XCTAssertFalse(atCutover)
                    XCTAssertTrue(caughtUp)
                    XCTAssertTrue(BillingUsageInvoiceJob().requiresCompleteDownloadLedger)
                    XCTAssertFalse(UsageRollupJob().requiresCompleteDownloadLedger)
                    throw RollBackFixture()
                }
                XCTFail("fixture transaction must not commit")
            } catch is RollBackFixture {}
        }
    }

    func testMeasuredUsageCutoverPreservesLegacyAndChargesOnlyObservedBytes() async throws {
        struct RollBackFixture: Error {}
        try await withDB { app, package in
            let artifact = try await self.artifact(app, package: package)
            let scope = try await package.$scope.get(on: app.db)
            let authorization = UUID()
            let cutover = FluentTransferLedger.bucketStart(Date()).addingTimeInterval(600)
            let before = cutover.addingTimeInterval(-1)
            let after = cutover.addingTimeInterval(1)
            let observed = cutover.addingTimeInterval(10)
            let beforeID = UUID()
            let afterID = UUID()
            let laterID = UUID()
            func event(id: UUID, reference: UUID, size: Int) throws -> DownloadDeliveryEvent {
                let line = try JSONSerialization.data(withJSONObject: [
                    "transfer_event": id.uuidString, "transfer_reference": reference.uuidString, "transfer_source": "registry",
                    "status": 206, "size": size, "ts": observed.timeIntervalSince1970, "request": ["method": "GET"],
                ])
                return try XCTUnwrap(DownloadDeliveryEvent.decodeAccessLog(line))
            }

            let beforeEvent = try event(id: beforeID, reference: beforeID, size: 17)
            let measured = try event(id: afterID, reference: afterID, size: 12)
            let laterEvent = try event(id: laterID, reference: laterID, size: 9)

            do {
                try await app.db.transaction { tx in
                    let sql = try XCTUnwrap(tx as? any SQLDatabase)
                    try await sql.raw("""
                        UPDATE organization_subscriptions SET environment = 'live', current_period_start = \(bind: before.addingTimeInterval(-120)),
                          overage_enabled_at = \(bind: before.addingTimeInterval(-120)),
                          billing_key = 'fixture-key', usage_authorization_id = \(bind: authorization),
                          usage_authorized_at = \(bind: before.addingTimeInterval(-120))
                        WHERE organization_id = \(bind: scope.$organization.id)
                        """).run()
                    try await sql.raw("INSERT INTO download_transfer_billing_cutover (effective_at) VALUES (\(bind: cutover))").run()
                    let legacy = FluentTransferLedger(database: tx)
                    let binding = FluentDownloadTransferReferenceStore(database: tx)
                    let delivery = FluentDownloadDeliveryStore(database: tx)
                    try await binding.bind(.init(id: beforeID, source: .registry, maximumBytes: 123, issuedAt: before), storageKey: artifact.storageKey)
                    try await legacy.record(storageKey: artifact.storageKey, requester: "anonymous", at: before)
                    try await binding.bind(.init(id: afterID, source: .registry, maximumBytes: 80, issuedAt: after), storageKey: artifact.storageKey)
                    try await legacy.record(storageKey: artifact.storageKey, requester: "anonymous", at: after)
                    try await sql.raw("""
                        UPDATE organization_subscriptions SET status = 'canceled', billing_key = NULL,
                          usage_authorization_id = NULL, usage_authorized_at = NULL
                        WHERE organization_id = \(bind: scope.$organization.id)
                        """).run()
                    try await binding.bind(.init(id: laterID, source: .registry, maximumBytes: 30, issuedAt: after), storageKey: artifact.storageKey)

                    _ = try await delivery.record(beforeEvent)
                    _ = try await delivery.record(measured)
                    _ = try await delivery.record(measured)
                    _ = try await delivery.record(laterEvent)
                    let rows = try await sql.raw("""
                        SELECT source_key, bytes, organization_id, environment, usage_authorization_id
                        FROM billing_usage_entries ORDER BY bytes DESC
                        """).all()
                    XCTAssertEqual(try rows.map { try $0.decode(column: "bytes", as: Int64.self) }, [123, 12, 9])
                    XCTAssertEqual(try rows.map { try $0.decode(column: "organization_id", as: UUID.self) },
                                   [scope.$organization.id, scope.$organization.id, scope.$organization.id])
                    XCTAssertEqual(try rows.map { try $0.decode(column: "environment", as: String.self) }, ["live", "live", "live"])
                    let billed = try XCTUnwrap(rows.dropFirst().first)
                    XCTAssertEqual(try billed.decode(column: "source_key", as: String.self), "delivery:" + afterID.uuidString.lowercased())
                    XCTAssertEqual(try billed.decode(column: "usage_authorization_id", as: UUID.self), authorization)
                    let manual = try XCTUnwrap(rows.last)
                    XCTAssertNil(try manual.decode(column: "usage_authorization_id", as: UUID?.self))

                    try await UsageRollupJob(now: { observed }).run(tx)
                    let rollups = try await UsageRollup.query(on: tx).filter(\.$organization.$id == scope.$organization.id).all()
                    XCTAssertEqual(rollups.count, 2)
                    XCTAssertEqual(rollups.reduce(0) { $0 + $1.transferBytes }, 144)
                    XCTAssertTrue(rollups.allSatisfy { $0.storageBytes == 123 })
                    throw RollBackFixture()
                }
                XCTFail("fixture transaction must not commit")
            } catch is RollBackFixture {}
        }
    }

    func testDownloadDeliveryImportDeduplicatesButRejectsConflictsAndUnknownReferences() async throws {
        try await withDB { app, package in
            let artifact = try await self.artifact(app, package: package)
            let now = Date(timeIntervalSince1970: 1_798_761_600)
            let reference = UUID()
            let eventID = UUID()
            let bindings = FluentDownloadTransferReferenceStore(database: app.db)
            let deliveries = FluentDownloadDeliveryStore(database: app.db)
            try await bindings.bind(.init(id: reference, source: .signed, maximumBytes: 123, issuedAt: now), storageKey: artifact.storageKey)

            func event(id: UUID, reference: UUID, bytes: Int64) throws -> DownloadDeliveryEvent {
                let line = try JSONSerialization.data(withJSONObject: [
                    "transfer_event": id.uuidString, "transfer_reference": reference.uuidString, "transfer_source": "signed",
                    "status": 206, "size": bytes, "ts": now.addingTimeInterval(1).timeIntervalSince1970,
                    "request": ["method": "GET"],
                ])
                return try XCTUnwrap(DownloadDeliveryEvent.decodeAccessLog(line))
            }

            let input = try event(id: eventID, reference: reference, bytes: 12)
            guard case .recorded = try await deliveries.record(input) else { return XCTFail("first observation must be recorded") }
            guard case .duplicate = try await deliveries.record(input) else { return XCTFail("identical replay must not add bytes") }
            for invalid in [
                try event(id: eventID, reference: reference, bytes: 13),
                try event(id: UUID(), reference: reference, bytes: 124),
                try event(id: UUID(), reference: UUID(), bytes: 1),
            ] {
                do {
                    _ = try await deliveries.record(invalid)
                    XCTFail("invalid observation must not be inserted")
                } catch is FluentDownloadDeliveryStore.Rejection {}
            }
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let rows = try await sql.raw("SELECT bytes FROM download_delivery_events").all()
            XCTAssertEqual(try rows.map { try $0.decode(column: "bytes", as: Int64.self) }, [12])
        }
    }

    func testDownloadTransferReferenceSnapshotsArtifactOwnerAndCapsItsBytes() async throws {
        try await withDB { app, package in
            let artifact = try await self.artifact(app, package: package)
            let owner = try await package.$scope.get(on: app.db).$organization.id
            let store = FluentDownloadTransferReferenceStore(database: app.db)
            let id = UUID()
            let now = Date()
            try await store.bind(.init(id: id, source: .registry, maximumBytes: 2, issuedAt: now), storageKey: artifact.storageKey)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let query = try await sql.raw("SELECT organization_id, artifact_id, source, maximum_bytes FROM download_transfer_references WHERE id = \(bind: id)").first()
            let row = try XCTUnwrap(query)
            XCTAssertEqual(try row.decode(column: "organization_id", as: UUID.self), owner)
            XCTAssertEqual(try row.decode(column: "artifact_id", as: UUID.self), try artifact.requireID())
            XCTAssertEqual(try row.decode(column: "source", as: String.self), "registry")
            XCTAssertEqual(try row.decode(column: "maximum_bytes", as: Int64.self), 2)

            do {
                try await store.bind(.init(id: UUID(), source: .signed, maximumBytes: 2, issuedAt: now), storageKey: artifact.storageKey)
                XCTFail("Signed reference must bind the archive's full size")
            } catch is FluentDownloadTransferReferenceStore.UnboundArtifact {}
        }
    }

    func testTransferBucketsAreIdempotentAndResolvePackageOwner() async throws {
        try await withDB { app, package in
            package.visibility = .public
            try await package.update(on: app.db)
            let artifact = try await self.artifact(app, package: package)
            let scope = try await package.$scope.get(on: app.db)
            let ledger = FluentTransferLedger(database: app.db)
            let start = Date(timeIntervalSince1970: 1_798_761_600)
            try await ledger.record(storageKey: artifact.storageKey, requester: "anonymous", at: start)
            try await ledger.record(storageKey: artifact.storageKey, requester: "anonymous", at: start.addingTimeInterval(599))
            let first = try await TransferRecord.query(on: app.db).all()
            XCTAssertEqual(first.count, 1)
            XCTAssertEqual(first.first?.$organization.id, scope.$organization.id)
            XCTAssertEqual(first.first?.bytes, 123)
            try await ledger.record(storageKey: artifact.storageKey, requester: "anonymous", at: start.addingTimeInterval(600))
            let second = try await TransferRecord.query(on: app.db).count()
            XCTAssertEqual(second, 2)
            let token = UUID().uuidString.lowercased()
            try await ledger.record(storageKey: artifact.storageKey, requester: token, at: start)
            let third = try await TransferRecord.query(on: app.db).count()
            XCTAssertEqual(third, 3)
        }
    }

    func testUsageRollupCatchesPreviousUTCMonthAndRefreshesWithoutDuplicates() async throws {
        try await withDB { app, package in
            let artifact = try await self.artifact(app, package: package)
            let now = ISO8601DateFormatter().date(from: "2026-11-03T12:00:00Z")!
            let ledger = FluentTransferLedger(database: app.db)
            for date in ["2026-10-31T23:59:59Z", "2026-11-01T00:00:00Z", "2026-09-30T23:59:59Z"] {
                try await ledger.record(storageKey: artifact.storageKey, requester: "anonymous", at: ISO8601DateFormatter().date(from: date)!)
            }
            let job = UsageRollupJob(now: { now })
            let first = try await JobScheduler.run(job, on: app.db, at: now)
            let repeated = try await JobScheduler.run(job, on: app.db, at: now)
            XCTAssertTrue(first)
            XCTAssertFalse(repeated)
            let rollups = try await UsageRollup.query(on: app.db).sort(\.$period).all()
            XCTAssertEqual(rollups.map(\.period), ["2026-10", "2026-11"])
            XCTAssertEqual(rollups.map(\.transferBytes), [123, 123])
            XCTAssertEqual(rollups.map(\.storageBytes), [123, 123])
            try await ledger.record(storageKey: artifact.storageKey, requester: "anonymous", at: now)
            let refreshed = try await JobScheduler.run(job, on: app.db, at: now.addingTimeInterval(3600))
            XCTAssertTrue(refreshed)
            let updated = try await UsageRollup.query(on: app.db).sort(\.$period).all()
            XCTAssertEqual(updated.count, 2)
            XCTAssertEqual(updated.map(\.transferBytes), [123, 246])
            let checkpoints = try await JobRun.query(on: app.db).filter(\.$job == job.name).all()
            XCTAssertEqual(checkpoints.filter { !$0.periodKey.hasPrefix("tick:") }.count, 2)
        }
    }

    func testUsageFailureRollsBackRollupsAndCheckpointsThenRetries() async throws {
        try await withDB { app, package in
            _ = try await self.artifact(app, package: package)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("ALTER TABLE job_runs ADD CONSTRAINT reject_usage_test CHECK (job <> 'usage-rollup')").run()
            let now = ISO8601DateFormatter().date(from: "2026-11-03T12:00:00Z")!
            do {
                try await JobScheduler.run(UsageRollupJob(now: { now }), on: app.db, at: now)
                XCTFail("완료 기록 실패가 전파되어야 한다")
            } catch {}
            let rollups = try await UsageRollup.query(on: app.db).count()
            let checkpoints = try await JobRun.query(on: app.db).count()
            XCTAssertEqual(rollups, 0)
            XCTAssertEqual(checkpoints, 0)
            try await sql.raw("ALTER TABLE job_runs DROP CONSTRAINT reject_usage_test").run()
            let retried = try await JobScheduler.run(UsageRollupJob(now: { now }), on: app.db, at: now)
            XCTAssertTrue(retried)
        }
    }

    func testConcurrentSchedulersOnlyOneAcquiresLock() async throws {
        try await withDB { app, _ in
            let entered = BillingJobGate(), release = BillingJobGate()
            let job = HoldingJob(entered: entered, release: release)
            let database = app.db
            let owner = Task {
                do { return try await JobScheduler.run(job, on: database) }
                catch { await release.open(); await entered.open(); throw error }
            }
            await entered.wait()
            do {
                let contender = try await JobScheduler.run(job, on: database)
                XCTAssertFalse(contender)
            } catch {
                await release.open()
                _ = try? await owner.value
                throw error
            }
            await release.open()
            let acquired = try await owner.value
            XCTAssertTrue(acquired)
            let count = try await JobRun.query(on: app.db).filter(\.$job == job.name).count()
            XCTAssertEqual(count, 1)
        }
    }

    private func input(_ app: Application, org: UUID, name: String, visibility: PackageVisibility = .private) async throws -> PublishInput {
        let coordinates = PublishCoordinates(scope: try Scope("acme"), name: try PackageName(name), version: try SemanticVersion("1.0.0"))
        let checksum = String(repeating: "b", count: 64)
        let row = try await Membership.query(on: app.db).filter(\.$organization.$id == org).filter(\.$role == .owner).first()
        let owner = try XCTUnwrap(row).$user.id
        let package = try await FluentOrgStore(database: app.db).bootstrapPackage(org: org, caller: owner,
            scope: "acme", name: name, visibility: visibility)
        let token = try Token(organizationID: org, userID: owner, name: "billing-test",
                              tokenHash: TokenHasher(pepper: "billing-fixture").generate().hash, scopes: [.write])
        try await token.create(on: app.db)
        let scopeRow = try await PackageScope.query(on: app.db).filter(\.$name == "acme").first()
        let scope = try XCTUnwrap(scopeRow)
        try await TokenPackageAccess(organizationID: org, scopeID: scope.requireID(), packageID: package.id,
                                     tokenID: token.requireID(), permission: .publish).create(on: app.db)
        return try PublishInput(coordinates: coordinates, identity: PublishIdentity(tokenID: token.requireID(), userID: owner,
            organizationID: org, actorLabel: "billing-test", scopes: [.write]),
            checksum: checksum, byteSize: 1, storageKey: PublishController.storageKey(coordinates, checksum: checksum),
            manifests: ExtractedPackage(defaultManifest: ExtractedManifest(filename: "Package.swift",
                content: "// swift-tools-version:5.9\n", swiftToolsVersion: nil, isDefault: true), versionedManifests: []), visibility: visibility)
    }

    func testFreePrivatePublishRollsBack() async throws {
        try await withDB { app, package in
            let scope = try await package.$scope.get(on: app.db)
            try await OrganizationSubscription.query(on: app.db).delete()
            let store = FluentPublishStore(database: app.db)
            do {
                try await store.publish(try await self.input(app, org: scope.$organization.id, name: "free-private"), storingArchive: {})
                XCTFail("Free private 게시가 허용됨")
            } catch {
                XCTAssertEqual(error as? PublishStoreError, .planLimitExceeded)
            }
            let releases = try await Release.query(on: app.db).count()
            let packages = try await RegistryCore.Package.query(on: app.db).count()
            XCTAssertEqual(releases, 0)
            XCTAssertEqual(packages, 1)
            let problem = PublishController.problem(for: .planLimitExceeded, instance: "/")
            XCTAssertEqual(problem.detail, "요금제 한도")
        }
    }

    func testProAllowsTenthPrivatePackageAndRejectsEleventh() async throws {
        try await withDB { app, package in
            let scope = try await package.$scope.get(on: app.db)
            let store = FluentPublishStore(database: app.db)
            for index in 2...10 {
                try await store.publish(try await self.input(app, org: scope.$organization.id, name: "private-\(index)"), storingArchive: {})
            }
            do {
                try await store.publish(try await self.input(app, org: scope.$organization.id, name: "private-11"), storingArchive: {})
                XCTFail("11번째 private 게시가 허용됨")
            } catch { XCTAssertEqual(error as? PublishStoreError, .planLimitExceeded) }
            let count = try await RegistryCore.Package.query(on: app.db).count()
            XCTAssertEqual(count, 10)
        }
    }

    func testStorageAtOrAboveLimitRejectsNewPublicPublish() async throws {
        for bytes in [10_000_000_000, 10_000_000_001] {
            try await withDB { app, package in
                _ = try await self.artifact(app, package: package, bytes: bytes)
                let scope = try await package.$scope.get(on: app.db)
                do {
                    try await FluentPublishStore(database: app.db).publish(
                        try await self.input(app, org: scope.$organization.id, name: "over-storage", visibility: .public), storingArchive: {})
                    XCTFail("저장 한도 이상 게시가 허용됨")
                } catch { XCTAssertEqual(error as? PublishStoreError, .planLimitExceeded) }
                let count = try await Artifact.query(on: app.db).count()
                XCTAssertEqual(count, 1)
            }
        }
    }
}

private struct HoldingJob: ScheduledJob {
    let name = "billing-lock-test"
    let interval: TimeInterval = 3600
    let entered: BillingJobGate
    let release: BillingJobGate

    func run(_ db: any Database) async throws {
        await entered.open()
        await release.wait()
    }
}

private actor BillingJobGate {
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
