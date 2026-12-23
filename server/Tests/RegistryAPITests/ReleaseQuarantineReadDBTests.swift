import Fluent
import Crypto
import FluentPostgresDriver
import RegistryCore
import SQLKit
import Vapor
import XCTest
import XCTVapor
@testable import RegistryAPI

final class ReleaseQuarantineReadDBTests: ReleaseLifecycleDBTestCase {
    func testQuarantineReadSurfaces() async throws {
        try await withDB { app, _, _, owner, _ in
            let packageRow = try await RegistryCore.Package.query(on: app.db).first()
            let package = try XCTUnwrap(packageRow)
            package.visibility = .public
            try await package.update(on: app.db)
            let release = try await Release.query(on: app.db).first()
            let id = try XCTUnwrap(release).requireID()
            let manifest = "// swift-tools-version:5.7\n"
            try await ManifestDocument(releaseID: id, swiftToolsVersion: nil, filename: "Package.swift",
                content: manifest, isDefault: true).create(on: app.db)
            let bytes: [UInt8] = [0x50, 0x4B, 0x05, 0x06] + Array(repeating: 0, count: 18)
            let key = "lifecycle/lib/1.0.0/source.zip"
            let checksum = SourceArchiveChecksum.sha256Hex(bytes)
            try await Artifact(releaseID: id, kind: .sourceArchive, checksum: checksum, byteSize: bytes.count, storageKey: key).create(on: app.db)
            let storage = InMemoryArtifactStore()
            try await storage.put(storageKey: key, bytes: bytes, contentType: "application/zip")
            app.packageQueryFactory = { req in FluentPackageQuery(database: req.db) }
            app.registryBaseURL = "https://registry.test"
            app.artifactStoreFactory = { _ in storage }
            configureTransferLedger(app)
            try self.installHTTP(app, caller: owner)
            let quarantine = ReleaseQuarantine()
            quarantine.id = id
            quarantine.createdAt = Date()
            for phase in 0...2 {
                if phase == 1 { try await quarantine.create(on: app.db) }
                if phase == 2 { try await quarantine.delete(on: app.db) }
                let hidden = phase == 1
                let expected: HTTPStatus = hidden ? .notFound : .ok
                try await app.test(.GET, "lifecycle/lib", afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let json = try JSONSerialization.jsonObject(with: Data(res.body.readableBytesView)) as? [String: Any]
                    let releases = try XCTUnwrap(json?["releases"] as? [String: Any])
                    XCTAssertEqual(Array(releases.keys), hidden ? [] : ["1.0.0"])
                })
                let path = "lifecycle/lib/1.0.0"
                try await app.test(.GET, path, afterResponse: { res async in XCTAssertEqual(res.status, expected) })
                try await app.test(.GET, "\(path)/Package.swift", afterResponse: { res async in
                    XCTAssertEqual(res.status, expected)
                    if !hidden { XCTAssertEqual(res.body.string, manifest) }
                })
                try await app.test(.GET, "\(path).zip", afterResponse: { res async in
                    XCTAssertEqual(res.status, expected)
                    if !hidden { XCTAssertEqual(Array(res.body.readableBytesView), bytes) }
                })
            }
        }
    }
}
