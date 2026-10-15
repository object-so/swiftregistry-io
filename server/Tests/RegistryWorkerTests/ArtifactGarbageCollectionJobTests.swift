import Foundation
import Fluent
import RegistryCore
import Vapor
import XCTest
@testable import RegistryAPI
@testable import RegistryWorker

final class ArtifactGarbageCollectionJobTests: XCTestCase {
    func testInvalidSafetyInputsFailBeforeDatabaseOrStorageAccess() async throws {
        let app = try await Application.make(.testing)
        do {
            do {
                _ = try await collectArtifactGarbage(on: app, olderThan: Date(timeIntervalSince1970: 1), writersFenced: false)
                XCTFail("An explicit writer fencing acknowledgement is required")
            } catch ArtifactGarbageCollectionError.writersNotFenced {}
            for cutoff in [Date().addingTimeInterval(3600), Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: .infinity)] {
                do {
                    _ = try await collectArtifactGarbage(on: app, olderThan: cutoff, writersFenced: true)
                    XCTFail("Cutoff must be finite and in the past")
                } catch ArtifactGarbageCollectionError.invalidCutoff {}
            }
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }

    func testWorkerCommandDeletesOnlyOrphanAndEmitsConfirmedCount() async throws {
        guard ProcessInfo.processInfo.environment["RUN_S3_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("S3 integration tests are not enabled")
        }
        try await ArtifactStorageClaimDBTests.withDB { app, package in
            let settings = try XCTUnwrap(S3Settings.build())
            let bucket = "gc-job-" + UUID().uuidString.lowercased()
            let bytes = Array(UUID().uuidString.utf8), referencedBytes = Array(UUID().uuidString.utf8)
            let key = "acme/tool/1.0.0/source-archive-" + SourceArchiveChecksum.sha256Hex(bytes) + ".zip"
            let referencedHash = SourceArchiveChecksum.sha256Hex(referencedBytes)
            let referenced = "acme/tool/1.0.0/source-archive-" + referencedHash + ".zip"
            var ownsBucket = false
            func cleanupBucket() async throws {
                for candidate in [key, referenced] { _ = try await settings.s3.deleteObject(.init(bucket: bucket, key: candidate)) }
                _ = try await settings.s3.deleteBucket(.init(bucket: bucket))
            }
            do {
                _ = try await settings.s3.createBucket(.init(bucket: bucket))
                ownsBucket = true
                let writer = S3ArtifactStore(s3: settings.s3, bucket: bucket, logger: app.logger)
                try await writer.put(storageKey: key, bytes: bytes, contentType: "application/zip")
                try await writer.put(storageKey: referenced, bytes: referencedBytes, contentType: "application/zip")
                let release = Release(packageID: try package.requireID(), version: try SemanticVersion("1.0.0"))
                try await release.create(on: app.db)
                try await Artifact(releaseID: release.requireID(), kind: .sourceArchive, checksum: referencedHash,
                    byteSize: referencedBytes.count, storageKey: referenced).create(on: app.db)
                let metadata = try await settings.s3.headObject(.init(bucket: bucket, key: key))
                let listing = try await settings.s3.listObjectsV2(.init(bucket: bucket))
                let listedDate = try XCTUnwrap(listing.contents?.first { $0.key == key }?.lastModified)
                // MinIO LIST retains finer timestamp precision than HEAD; respect both without sleeping.
                let observedAge = Date().timeIntervalSince(max(listedDate, try XCTUnwrap(metadata.lastModified)))
                XCTAssertGreaterThan(observedAge, 0)
                let age = String(observedAge / 7200)
                let rejected = try Self.worker(["gc", "--minimum-age-hours", age], bucket: bucket)
                XCTAssertNotEqual(rejected.code, 0)
                XCTAssertTrue(rejected.output.contains("--writers-fenced"))
                _ = try await settings.s3.headObject(.init(bucket: bucket, key: key))
                let result = try Self.worker(["gc", "--minimum-age-hours", age, "--writers-fenced"], bucket: bucket)
                XCTAssertEqual(result.code, 0, result.output)
                XCTAssertEqual(result.output.components(separatedBy: "Artifact GC metric").count - 1, 1, result.output)
                XCTAssertTrue(result.output.contains("metric=artifact_gc_orphans_swept"), result.output)
                XCTAssertTrue(result.output.contains("value=1"), result.output)
                XCTAssertTrue(result.output.contains("orphans_swept=1"), result.output)
                do { _ = try await settings.s3.headObject(.init(bucket: bucket, key: key)); XCTFail("Orphan must actually be deleted") }
                catch { XCTAssertTrue(S3ArtifactStore.isObjectAbsent(error)) }
                _ = try await settings.s3.headObject(.init(bucket: bucket, key: referenced))
                let next = try Self.worker(["gc", "--minimum-age-hours", age, "--writers-fenced"], bucket: bucket)
                XCTAssertEqual(next.code, 0, next.output)
                XCTAssertFalse(next.output.contains("Artifact GC metric"), next.output)
                XCTAssertTrue(next.output.contains("orphans_swept=0"), next.output)
                let failed = try Self.worker(["gc", "--minimum-age-hours", age, "--writers-fenced"], bucket: bucket + "-missing")
                XCTAssertNotEqual(failed.code, 0)
                XCTAssertTrue(failed.output.contains("Artifact GC failed;"), failed.output)
                XCTAssertFalse(failed.output.contains("NoSuchBucket"), failed.output)
                XCTAssertFalse(failed.output.contains("Artifact GC metric"), failed.output)
                let count = try await Artifact.query(on: app.db).count()
                XCTAssertEqual(count, 1)
                try await cleanupBucket()
                ownsBucket = false
                try await settings.client.shutdown()
            } catch {
                if ownsBucket { try? await cleanupBucket() }
                try? await settings.client.shutdown()
                throw error
            }
        }
    }

    private static func worker(_ arguments: [String], bucket: String) throws -> (output: String, code: Int32) {
        let directory: URL
        #if os(macOS)
        directory = try XCTUnwrap(Bundle.allBundles.first { $0.bundlePath.hasSuffix(".xctest") }).bundleURL.deletingLastPathComponent()
        #else
        directory = Bundle.main.bundleURL
        #endif
        let process = Process()
        process.executableURL = directory.appendingPathComponent("RegistryWorker")
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["SWIFTREGISTRY_ENV"] = "testing"
        environment["S3_BUCKET_ARTIFACTS"] = bucket
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (output, process.terminationStatus)
    }
}
