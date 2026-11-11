import Fluent
import Foundation
import Logging
import SotoS3
import SQLKit
import XCTest
@testable import RegistryAPI
@testable import RegistryWorker
@testable import RegistryCore

final class ArtifactGarbageCollectorTests: XCTestCase {
    private static let old = Date(timeIntervalSince1970: 1000)
    private static let cutoff = Date(timeIntervalSince1970: 2000)
    private static let young = Date(timeIntervalSince1970: 3000)
    private enum Fault: Error { case head, delete, list }

    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        func add(_ event: String) { lock.withLock { recorded.append(event) } }
        var all: [String] { lock.withLock { recorded } }
    }

    private static func key(_ hex: String) -> String {
        "acme/tool/1.0.0/source-archive-" + String(repeating: hex, count: 64) + ".zip"
    }

    private static func page(_ keys: [String], next: String? = nil) -> S3.ListObjectVersionsOutput {
        .init(isTruncated: next != nil, nextKeyMarker: next,
              nextVersionIdMarker: next == nil ? nil : "fixture-version",
              versions: keys.map { .init(key: $0, lastModified: old, versionId: "fixture-version") })
    }

    private static func assertReleased(_ key: String, claims: ArtifactStorageClaims) async throws {
        let value = try await claims.beginPublishing(storageKey: key)
        let claim = try XCTUnwrap(value)
        try await claims.releasePublishing(claim)
    }

    private static func rejectAuditInserts(on database: any Database) async throws {
        let sql = try XCTUnwrap(database as? any SQLDatabase)
        try await sql.raw("""
            CREATE OR REPLACE FUNCTION reject_gc_audit_fixture() RETURNS trigger AS $$
            BEGIN RAISE EXCEPTION 'fixture audit rejection'; END;
            $$ LANGUAGE plpgsql
            """).run()
        try await sql.raw("""
            CREATE TRIGGER reject_gc_audit_fixture BEFORE INSERT ON audit_events
            FOR EACH ROW EXECUTE FUNCTION reject_gc_audit_fixture()
            """).run()
    }

    func testDeletionPersistsRequiredAuditIntentAndReceipt() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let key = Self.key("a")
            let collector = ArtifactGarbageCollector(claims: claims,
                list: { _, _ in Self.page([key]) },
                head: { _, _ in .init(lastModified: Self.old) },
                delete: { _, _ in
                    let intent = try await AuditEvent.query(on: app.db).filter(\.$subject == key).all()
                    XCTAssertEqual(intent.count, 1, "DELETE must have a durable audit intent first")
                    XCTAssertEqual(intent.first?.action, "artifact.gc.delete.requested")
                    XCTAssertEqual(intent.first?.outcome, .requested)
                }, onDeleted: {})
            let deleted = try await collector.sweep(olderThan: Self.cutoff)
            XCTAssertEqual(deleted, 1)
            let rows = try await AuditEvent.query(on: app.db).filter(\.$subject == key).all()
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(Set(rows.map(\.action)), ["artifact.gc.delete.requested", "artifact.gc.delete.succeeded"])
            XCTAssertEqual(Set(rows.map { $0.outcome.rawValue }), ["requested", "success"])
            XCTAssertTrue(rows.allSatisfy { $0.actorLabel == "artifact-gc worker" && $0.createdAt != nil })
            XCTAssertTrue(rows.allSatisfy { $0.$actor.id == nil && $0.$organization.id == nil })
            try await Self.assertReleased(key, claims: claims)
        }
    }

    func testAuditIntentFailurePreventsDeletionAndReleasesUnsentClaim() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let events = Events(), key = Self.key("a")
            try await Self.rejectAuditInserts(on: app.db)
            let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in Self.page([key]) },
                head: { _, _ in .init(lastModified: Self.old) },
                delete: { _, _ in events.add("delete") }, onDeleted: { events.add("metric") })
            do { _ = try await collector.sweep(olderThan: Self.cutoff); XCTFail("Missing required intent accepted") }
            catch {}
            XCTAssertEqual(events.all, [])
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(audits, 0)
            try await Self.assertReleased(key, claims: claims)
        }
    }

    func testAuditReceiptFailureRetainsClaimAfterConfirmedDeletion() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let events = Events(), key = Self.key("a")
            let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in Self.page([key]) },
                head: { _, _ in .init(lastModified: Self.old) }, delete: { _, _ in
                    events.add("delete")
                    try await Self.rejectAuditInserts(on: app.db)
                }, onDeleted: { events.add("metric") })
            do { _ = try await collector.sweep(olderThan: Self.cutoff); XCTFail("Missing required receipt accepted") }
            catch {}
            XCTAssertEqual(events.all, ["delete", "metric"])
            let rows = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows.first?.outcome, .requested)
            let publisher = try await claims.beginPublishing(storageKey: key)
            XCTAssertNil(publisher)
        }
    }

    func testSweepFiltersCandidatesRechecksAgeAndFollowsPages() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let events = Events()
            let a = Self.key("a"), b = Self.key("b"), d = Self.key("d"), e = Self.key("e"), f = Self.key("f")
            let collector = ArtifactGarbageCollector(claims: claims, list: { token, _ in
                events.add("list:" + (token ?? "first"))
                if token == nil {
                    return .init(isTruncated: true, nextKeyMarker: "next", nextVersionIdMarker: "fixture-version",
                        versions: [.init(key: a, lastModified: Self.old, versionId: "fixture-version"),
                                   .init(key: b, lastModified: Self.cutoff, versionId: "fixture-version"),
                                   .init(key: "legacy.zip", lastModified: Self.old, versionId: "fixture-version"),
                                   .init(key: d, lastModified: Self.old, versionId: "fixture-version"),
                                   .init(key: f, lastModified: Self.old, versionId: "fixture-version")])
                }
                XCTAssertEqual(token, "next")
                return Self.page([e])
            }, head: { key, _ in
                events.add("head:" + key)
                let publisher = try await claims.beginPublishing(storageKey: key)
                XCTAssertNil(publisher, "HEAD must run after a durable deleting claim")
                return .init(lastModified: key == d ? Self.young : key == f ? Self.cutoff : Self.old)
            }, delete: { key, _ in
                let publisher = try await claims.beginPublishing(storageKey: key)
                XCTAssertNil(publisher, "DELETE must remain fenced")
                events.add("delete:" + key)
            }, onDeleted: { events.add("metric") })
            let deleted = try await collector.sweep(olderThan: Self.cutoff)
            XCTAssertEqual(deleted, 2)
            XCTAssertEqual(events.all.filter { $0.hasPrefix("list:") }, ["list:first", "list:next"])
            XCTAssertEqual(events.all.filter { $0.hasPrefix("head:") }, ["head:" + a, "head:" + d, "head:" + f, "head:" + e])
            XCTAssertEqual(events.all.filter { $0.hasPrefix("delete:") }, ["delete:" + a, "delete:" + e])
            XCTAssertEqual(events.all.filter { $0 == "metric" }.count, 2)
            for key in [a, b, d, e, f] { try await Self.assertReleased(key, claims: claims) }
        }
    }

    func testReferencedAndLivePublishingObjectsNeverReachStorage() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let claims = try ArtifactStorageClaims(database: app.db)
            let referenced = Self.key("a"), publishing = Self.key("b")
            let release = Release(packageID: try package.requireID(), version: try SemanticVersion("1.0.0"))
            try await release.create(on: app.db)
            try await Artifact(releaseID: release.requireID(), kind: .sourceArchive, checksum: String(repeating: "a", count: 64),
                               byteSize: 1, storageKey: referenced).create(on: app.db)
            let publication = try await claims.beginPublishing(storageKey: publishing)
            XCTAssertNotNil(publication)
            let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in Self.page([referenced, publishing]) },
                head: { _, _ in XCTFail("Referenced/live publishing objects must be excluded before HEAD"); return .init(lastModified: Self.old) },
                delete: { _, _ in XCTFail("Protected objects must not be deleted") }, onDeleted: { XCTFail("No deletion metric") })
            let deleted = try await collector.sweep(olderThan: Self.cutoff)
            XCTAssertEqual(deleted, 0)
            let count = try await Artifact.query(on: app.db).count()
            XCTAssertEqual(count, 1)
            try await claims.releasePublishing(try XCTUnwrap(publication))
        }
    }

    func testHeadFailureAbsenceAndMissingMetadataReleaseUnsentClaims() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            for mode in 0..<3 {
                let key = Self.key(String(mode))
                let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in Self.page([key]) }, head: { _, _ in
                    if mode == 0 { throw Fault.head }
                    if mode == 1 { throw S3ErrorType.noSuchKey }
                    return .init()
                }, delete: { _, _ in XCTFail("No DELETE after failed/absent/unknown HEAD") }, onDeleted: { XCTFail("No metric") })
                do {
                    let deleted = try await collector.sweep(olderThan: Self.cutoff)
                    XCTAssertEqual(deleted, 0)
                    if mode == 0 { XCTFail("HEAD errors must propagate") }
                } catch Fault.head { XCTAssertEqual(mode, 0) }
                try await Self.assertReleased(key, claims: claims)
            }
            let audits = try await AuditEvent.query(on: app.db).count()
            XCTAssertEqual(audits, 0)
        }
    }

    func testAmbiguousDeleteRetainsClaimAndPreventsSecondAttempt() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            let key = Self.key("a"), events = Events()
            let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in Self.page([key]) },
                head: { _, _ in events.add("head"); return .init(lastModified: Self.old) },
                delete: { _, _ in events.add("delete"); throw Fault.delete }, onDeleted: { events.add("metric") })
            do { _ = try await collector.sweep(olderThan: Self.cutoff); XCTFail("DELETE error must propagate") }
            catch Fault.delete {}
            let publisher = try await claims.beginPublishing(storageKey: key)
            XCTAssertNil(publisher)
            let next = try await collector.sweep(olderThan: Self.cutoff)
            XCTAssertEqual(next, 0)
            XCTAssertEqual(events.all, ["head", "delete"])
            let audits = try await AuditEvent.query(on: app.db).all()
            XCTAssertEqual(audits.count, 1)
            XCTAssertEqual(audits.first?.outcome, .requested)
        }
    }

    func testCancellationBeforeDeleteReleasesClaimButDuringDeleteRetainsIt() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            for cancelInHead in [true, false] {
                let key = Self.key(cancelInHead ? "a" : "b"), events = Events()
                let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in Self.page([key]) }, head: { _, _ in
                    if cancelInHead { withUnsafeCurrentTask { $0?.cancel() } }
                    return .init(lastModified: Self.old)
                }, delete: { _, _ in
                    events.add("delete")
                    withUnsafeCurrentTask { $0?.cancel() }
                    try Task.checkCancellation()
                }, onDeleted: { XCTFail("Cancelled DELETE must not count") })
                let operation = Task { try await collector.sweep(olderThan: Self.cutoff) }
                do { _ = try await operation.value; XCTFail("Cancellation must propagate") }
                catch is CancellationError {}
                if cancelInHead {
                    XCTAssertTrue(events.all.isEmpty)
                    try await Self.assertReleased(key, claims: claims)
                } else {
                    XCTAssertEqual(events.all, ["delete"])
                    let publisher = try await claims.beginPublishing(storageKey: key)
                    XCTAssertNil(publisher)
                }
                let audits = try await AuditEvent.query(on: app.db).filter(\.$subject == key).all()
                XCTAssertEqual(audits.count, cancelInHead ? 0 : 1)
                XCTAssertFalse(audits.contains { $0.outcome == .success })
            }
        }
    }

    func testCompletedDeletionMetricSurvivesLaterPageFailure() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db), events = Events()
            let key = Self.key("a")
            let collector = ArtifactGarbageCollector(claims: claims, list: { token, _ in
                if token != nil { throw Fault.list }
                return Self.page([key], next: "next")
            }, head: { _, _ in .init(lastModified: Self.old) }, delete: { _, _ in events.add("delete") }, onDeleted: { events.add("metric") })
            do { _ = try await collector.sweep(olderThan: Self.cutoff); XCTFail("List failure must propagate") }
            catch Fault.list {}
            XCTAssertEqual(events.all, ["delete", "metric"])
            try await Self.assertReleased(key, claims: claims)
        }
    }

    func testMissingAndRepeatedPaginationTokensFailClosed() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db)
            for mode in 0..<4 {
                let events = Events()
                let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in
                    events.add("list")
                    if events.all.count > 2 { throw Fault.list }
                    if mode == 0 { return .init() }
                    return .init(isTruncated: true, nextKeyMarker: mode == 1 ? nil : "same", nextVersionIdMarker: mode == 3 ? "" : nil)
                }, head: { _, _ in XCTFail("No candidate"); return .init() }, delete: { _, _ in XCTFail("No DELETE") }, onDeleted: {})
                do { _ = try await collector.sweep(olderThan: Self.cutoff); XCTFail("Malformed pagination must fail") }
                catch ArtifactGarbageCollector.CollectorError.invalidPagination {}
                XCTAssertEqual(events.all.count, mode >= 2 ? 2 : 1)
            }
        }
    }

    func testVersionPaginationAdvancesWithinTheSameKey() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let key = Self.key("a"), events = Events()
            let collector = ArtifactGarbageCollector(claims: try ArtifactStorageClaims(database: app.db), list: { marker, version in
                if marker == nil {
                    XCTAssertNil(version)
                    return .init(isTruncated: true, nextKeyMarker: key, nextVersionIdMarker: "v1",
                                 versions: [.init(key: key, lastModified: Self.old, versionId: "v1")])
                }
                XCTAssertEqual(marker, key)
                if version == "v1" {
                    return .init(isTruncated: true, nextKeyMarker: key, nextVersionIdMarker: "v2",
                                 versions: [.init(key: key, lastModified: Self.old, versionId: "v2")])
                }
                XCTAssertEqual(version, "v2")
                return .init(isTruncated: false, versions: [.init(key: key, lastModified: Self.old, versionId: "v3")])
            }, head: { _, version in
                events.add("head:" + version)
                return .init(lastModified: Self.old)
            }, delete: { _, version in events.add("delete:" + version) }, onDeleted: {})
            let deleted = try await collector.sweep(olderThan: Self.cutoff)
            XCTAssertEqual(deleted, 3)
            XCTAssertEqual(events.all, ["head:v1", "delete:v1", "head:v2", "delete:v2", "head:v3", "delete:v3"])
        }
    }

    func testMissingVersionIDsFailBeforeClaimsOrStorageRequests() async throws {
        try await ArtifactStorageClaimDBTests.withDB { app, _ in
            let claims = try ArtifactStorageClaims(database: app.db), key = Self.key("a")
            for version in [nil, ""] as [String?] {
                let collector = ArtifactGarbageCollector(claims: claims, list: { _, _ in
                    .init(isTruncated: false, versions: [.init(key: key, lastModified: Self.old, versionId: version)])
                }, head: { _, _ in XCTFail("No HEAD without a version ID"); return .init() },
                   delete: { _, _ in XCTFail("No DELETE without a version ID") }, onDeleted: {})
                do { _ = try await collector.sweep(olderThan: Self.cutoff); XCTFail("Missing version ID must fail") }
                catch ArtifactGarbageCollector.CollectorError.missingVersionID {}
                try await Self.assertReleased(key, claims: claims)
            }
        }
    }

    func testLiveMinIOCollectorPreservesReferencedAndLegacyObjects() async throws {
        guard ProcessInfo.processInfo.environment["RUN_S3_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("S3 integration tests are not enabled")
        }
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let settings = try XCTUnwrap(S3Settings.build())
            let endpoint = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ENDPOINT"])
            let access = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ACCESS_KEY_ID"])
            let secret = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_SECRET_ACCESS_KEY"])
            let bucket = "gc-fixture-" + UUID().uuidString.lowercased()
            let client = S3ArtifactDeletionClient(credentialProvider: .static(accessKeyId: access, secretAccessKey: secret),
                                                  region: .init(rawValue: ProcessInfo.processInfo.environment["S3_REGION"] ?? "us-east-1"),
                                                  endpoint: endpoint, bucket: bucket, timeout: .seconds(2))
            let referencedBytes = Array(UUID().uuidString.utf8), orphanBytes = Array(UUID().uuidString.utf8)
            let referencedHash = SourceArchiveChecksum.sha256Hex(referencedBytes)
            let referenced = "acme/tool/1.0.0/source-archive-" + referencedHash + ".zip"
            let orphan = "acme/tool/1.0.0/source-archive-" + SourceArchiveChecksum.sha256Hex(orphanBytes) + ".zip"
            let fillerKeys = (0..<1000).map { "aaa-legacy-\($0)" }
            let keys = [referenced, orphan, "legacy.zip"] + fillerKeys
            var ownsBucket = false
            func cleanupBucket() async throws {
                for key in keys { _ = try await settings.s3.deleteObject(.init(bucket: bucket, key: key)) }
                _ = try await settings.s3.deleteBucket(.init(bucket: bucket))
            }
            do {
                _ = try await settings.s3.createBucket(.init(bucket: bucket))
                ownsBucket = true
                let writer = S3ArtifactStore(s3: settings.s3, bucket: bucket, logger: Logger(label: "test.gc"))
                try await writer.put(storageKey: referenced, bytes: referencedBytes, contentType: "application/zip")
                try await writer.put(storageKey: orphan, bytes: orphanBytes, contentType: "application/zip")
                try await writer.put(storageKey: "legacy.zip", bytes: [1], contentType: "application/zip")
                for key in fillerKeys { try await writer.put(storageKey: key, bytes: [1], contentType: "application/octet-stream") }
                let firstPage = try await client.list(keyMarker: nil, versionIDMarker: nil)
                XCTAssertEqual(firstPage.isTruncated, true)
                XCTAssertEqual(Set(firstPage.versions?.compactMap(\.key) ?? []), Set(fillerKeys))
                let release = Release(packageID: try package.requireID(), version: try SemanticVersion("1.0.0"))
                try await release.create(on: app.db)
                try await Artifact(releaseID: release.requireID(), kind: .sourceArchive, checksum: referencedHash,
                                   byteSize: referencedBytes.count, storageKey: referenced).create(on: app.db)
                let metadata = try await client.head(storageKey: orphan)
                let cutoff = try XCTUnwrap(metadata.lastModified).addingTimeInterval(1)
                let claims = try ArtifactStorageClaims(database: app.db), events = Events()
                let collector = ArtifactGarbageCollector.live(claims: claims, deletionClient: client, onDeleted: { events.add("metric") })
                let deleted = try await collector.sweep(olderThan: cutoff)
                XCTAssertEqual(deleted, 1)
                XCTAssertEqual(events.all, ["metric"])
                _ = try await settings.s3.headObject(.init(bucket: bucket, key: referenced))
                _ = try await settings.s3.headObject(.init(bucket: bucket, key: "legacy.zip"))
                let preserved = try await client.list(keyMarker: nil, versionIDMarker: nil)
                XCTAssertEqual(Set(preserved.versions?.compactMap(\.key) ?? []), Set(fillerKeys))
                do {
                    _ = try await settings.s3.headObject(.init(bucket: bucket, key: orphan))
                    XCTFail("Only the orphan must be absent")
                } catch { XCTAssertTrue(S3ArtifactStore.isObjectAbsent(error)) }
                try await Self.assertReleased(orphan, claims: claims)
                try await cleanupBucket()
                ownsBucket = false
                try await client.shutdown()
                try await settings.client.shutdown()
            } catch {
                if ownsBucket { try? await cleanupBucket() }
                try? await client.shutdown(); try? await settings.client.shutdown()
                throw error
            }
        }
    }

    func testVersionedSweepReclaimsAllOrphanVersionsIncludingHiddenKeys() async throws {
        guard ProcessInfo.processInfo.environment["RUN_S3_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("S3 integration tests are not enabled")
        }
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let settings = try XCTUnwrap(S3Settings.build())
            let endpoint = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ENDPOINT"])
            let access = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ACCESS_KEY_ID"])
            let secret = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_SECRET_ACCESS_KEY"])
            let bucket = "gc-versions-" + UUID().uuidString.lowercased()
            let client = S3ArtifactDeletionClient(credentialProvider: .static(accessKeyId: access, secretAccessKey: secret),
                region: .init(rawValue: ProcessInfo.processInfo.environment["S3_REGION"] ?? "us-east-1"),
                endpoint: endpoint, bucket: bucket, timeout: .seconds(2))
            let referenced = Self.key("a"), orphan = Self.key("b"), hidden = Self.key("c")
            var ownsBucket = false
            func cleanupBucket() async throws {
                let page = try await settings.s3.listObjectVersions(.init(bucket: bucket))
                for version in page.versions ?? [] {
                    _ = try await settings.s3.deleteObject(.init(bucket: bucket, key: XCTUnwrap(version.key), versionId: XCTUnwrap(version.versionId)))
                }
                for marker in page.deleteMarkers ?? [] {
                    _ = try await settings.s3.deleteObject(.init(bucket: bucket, key: XCTUnwrap(marker.key), versionId: XCTUnwrap(marker.versionId)))
                }
                _ = try await settings.s3.deleteBucket(.init(bucket: bucket))
            }
            do {
                _ = try await settings.s3.createBucket(.init(bucket: bucket))
                ownsBucket = true
                _ = try await settings.s3.putBucketVersioning(.init(bucket: bucket, versioningConfiguration: .init(status: .enabled)))
                for key in [referenced, orphan, orphan, hidden, "legacy.zip"] {
                    _ = try await settings.s3.putObject(.init(body: .init(bytes: [1, 2, 3]), bucket: bucket, key: key))
                }
                _ = try await settings.s3.deleteObject(.init(bucket: bucket, key: hidden))
                let release = Release(packageID: try package.requireID(), version: try SemanticVersion("1.0.0"))
                try await release.create(on: app.db)
                try await Artifact(releaseID: release.requireID(), kind: .sourceArchive, checksum: String(repeating: "a", count: 64),
                    byteSize: 3, storageKey: referenced).create(on: app.db)
                let created = try await settings.s3.listObjectVersions(.init(bucket: bucket))
                XCTAssertEqual(created.versions?.count, 5)
                let cutoff = try XCTUnwrap(created.versions?.compactMap(\.lastModified).max()).addingTimeInterval(1)
                let events = Events()
                let collector = ArtifactGarbageCollector(claims: try ArtifactStorageClaims(database: app.db), list: { key, version in
                    try await settings.s3.listObjectVersions(.init(bucket: bucket, keyMarker: key, maxKeys: 1, versionIdMarker: version))
                }, head: { try await client.head(storageKey: $0, versionID: $1) },
                   delete: { try await client.delete(storageKey: $0, versionID: $1) }, onDeleted: { events.add("metric") })
                let deleted = try await collector.sweep(olderThan: cutoff)
                XCTAssertEqual(deleted, 3, "Both visible orphan versions and the hidden orphan version must be reclaimed")
                XCTAssertEqual(events.all, ["metric", "metric", "metric"])
                let remaining = try await settings.s3.listObjectVersions(.init(bucket: bucket))
                XCTAssertEqual(Set(remaining.versions?.compactMap(\.key) ?? []), Set([referenced, "legacy.zip"]))
                XCTAssertEqual(remaining.versions?.count, 2)
                XCTAssertEqual(remaining.deleteMarkers?.count, 1, "Keep zero-byte markers instead of resurrecting older versions")
                _ = try await settings.s3.headObject(.init(bucket: bucket, key: referenced))
                try await cleanupBucket()
                ownsBucket = false
                try await client.shutdown()
                try await settings.client.shutdown()
            } catch {
                if ownsBucket { try? await cleanupBucket() }
                try? await client.shutdown(); try? await settings.client.shutdown()
                throw error
            }
        }
    }

    func testLivePublishAndCollectorFenceBothStorageOrderings() async throws {
        guard ProcessInfo.processInfo.environment["RUN_S3_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("S3 integration tests are not enabled")
        }
        for publisherFirst in [true, false] {
            try await ArtifactStorageClaimDBTests.withDB { app, package in
                let settings = try XCTUnwrap(S3Settings.build())
                let endpoint = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ENDPOINT"])
                let access = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ACCESS_KEY_ID"])
                let secret = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_SECRET_ACCESS_KEY"])
                let bucket = "gc-race-" + UUID().uuidString.lowercased()
                let client = S3ArtifactDeletionClient(credentialProvider: .static(accessKeyId: access, secretAccessKey: secret),
                    region: .init(rawValue: ProcessInfo.processInfo.environment["S3_REGION"] ?? "us-east-1"),
                    endpoint: endpoint, bucket: bucket, timeout: .seconds(2))
                let bytes = Array(UUID().uuidString.utf8)
                let checksum = SourceArchiveChecksum.sha256Hex(bytes)
                let coordinates = PublishCoordinates(scope: try Scope("acme"), name: try PackageName("tool"), version: try SemanticVersion("1.0.0"))
                let key = PublishController.storageKey(coordinates, checksum: checksum)
                var ownsBucket = false
                func cleanupBucket() async throws {
                    _ = try await settings.s3.deleteObject(.init(bucket: bucket, key: key))
                    _ = try await settings.s3.deleteBucket(.init(bucket: bucket))
                }
                do {
                    _ = try await settings.s3.createBucket(.init(bucket: bucket))
                    ownsBucket = true
                    let writer = S3ArtifactStore(s3: settings.s3, bucket: bucket, logger: Logger(label: "test.gc.race"))
                    let organizationValue = try await Organization.query(on: app.db).first()
                    let organization = try XCTUnwrap(organizationValue)
                    let org = try organization.requireID()
                    let token = try Token(organizationID: org, name: "gc-race",
                                          tokenHash: TokenHasher(pepper: "gc-race-fixture").generate().hash, scopes: [.write])
                    try await token.create(on: app.db)
                    try await TokenPackageAccess(organizationID: org, scopeID: package.$scope.id, packageID: package.requireID(),
                                                 tokenID: token.requireID(), permission: .publish).create(on: app.db)
                    let input = PublishInput(coordinates: coordinates,
                        identity: PublishIdentity(tokenID: try token.requireID(), organizationID: org, actorLabel: "gc-race", scopes: [.write]),
                        checksum: checksum, byteSize: bytes.count, storageKey: key,
                        manifests: ExtractedPackage(defaultManifest: ExtractedManifest(filename: "Package.swift",
                            content: "// swift-tools-version:5.9\nimport PackageDescription\n", swiftToolsVersion: nil, isDefault: true), versionedManifests: []))
                    let store = FluentPublishStore(database: app.db)
                    let claims = try ArtifactStorageClaims(database: app.db), events = Events()
                    if publisherFirst {
                        try await store.publish(input, storingArchive: {
                            try await writer.put(storageKey: key, bytes: bytes, contentType: "application/zip")
                            let metadata = try await client.head(storageKey: key)
                            let cutoff = try XCTUnwrap(metadata.lastModified).addingTimeInterval(1)
                            // Publish remains in flight after PUT and before its DB persistence transaction.
                            let sweep = Task {
                                try await ArtifactGarbageCollector.live(claims: claims, deletionClient: client,
                                    onDeleted: { events.add("metric") }).sweep(olderThan: cutoff)
                            }
                            let deleted = try await sweep.value
                            XCTAssertEqual(deleted, 0)
                            _ = try await client.head(storageKey: key)
                            events.add("upload")
                        })
                        XCTAssertEqual(events.all, ["upload"])
                    } else {
                        try await writer.put(storageKey: key, bytes: bytes, contentType: "application/zip")
                        let metadata = try await client.head(storageKey: key)
                        let cutoff = try XCTUnwrap(metadata.lastModified).addingTimeInterval(1)
                        let collector = ArtifactGarbageCollector(claims: claims, list: { try await client.list(keyMarker: $0, versionIDMarker: $1) },
                            head: { try await client.head(storageKey: $0, versionID: $1) }, delete: { candidate, versionID in
                                let publish = Task {
                                    try await store.publish(input, storingArchive: {
                                        events.add("blocked-upload")
                                        try await writer.put(storageKey: key, bytes: bytes, contentType: "application/zip")
                                    })
                                }
                                do { _ = try await publish.value; XCTFail("Deleting claim must reject publish before PUT") }
                                catch PublishStoreError.artifactBusy {}
                                XCTAssertTrue(events.all.isEmpty)
                                try await client.delete(storageKey: candidate, versionID: versionID)
                            }, onDeleted: { events.add("metric") })
                        let deleted = try await collector.sweep(olderThan: cutoff)
                        XCTAssertEqual(deleted, 1)
                        XCTAssertEqual(events.all, ["metric"])
                        do { _ = try await client.head(storageKey: key); XCTFail("GC must actually delete the unreferenced object") }
                        catch { XCTAssertTrue(S3ArtifactStore.isObjectAbsent(error)) }
                        try await store.publish(input, storingArchive: {
                            events.add("upload")
                            try await writer.put(storageKey: key, bytes: bytes, contentType: "application/zip")
                        })
                        XCTAssertEqual(events.all, ["metric", "upload"])
                    }
                    let artifacts = try await Artifact.query(on: app.db).all()
                    XCTAssertEqual(artifacts.map(\.storageKey), [key])
                    XCTAssertEqual(artifacts.map(\.checksum), [checksum])
                    let metadata = try await client.head(storageKey: key)
                    XCTAssertEqual(metadata.contentLength, Int64(bytes.count))
                    let cutoff = try XCTUnwrap(metadata.lastModified).addingTimeInterval(1)
                    let deleted = try await ArtifactGarbageCollector.live(claims: claims, deletionClient: client,
                        onDeleted: { XCTFail("Committed publication must be preserved") }).sweep(olderThan: cutoff)
                    XCTAssertEqual(deleted, 0)
                    _ = try await client.head(storageKey: key)
                    try await cleanupBucket()
                    ownsBucket = false
                    try await client.shutdown()
                    try await settings.client.shutdown()
                } catch {
                    if ownsBucket { try? await cleanupBucket() }
                    try? await client.shutdown(); try? await settings.client.shutdown()
                    throw error
                }
            }
        }
    }
}
