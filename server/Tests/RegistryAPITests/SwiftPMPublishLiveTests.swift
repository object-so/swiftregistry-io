import XCTVapor
import Fluent
import SQLKit
import NIOSSL
import RegistryCore
@testable import RegistryAPI

final class SwiftPMPublishLiveTests: XCTestCase {
    func testRealSwiftPMPublishesPrivatePackage() async throws {
        guard Environment.get("RUN_SWIFTPM_LIVE_TESTS") == "1" else {
            throw XCTSkip("Real SwiftPM requires an isolated test container and dedicated database.")
        }
        let runID = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_RUN_ID"))
        guard runID.count == 16, runID.utf8.allSatisfy({ (97...102).contains($0) || (48...57).contains($0) }),
              let databaseURL = Environment.get("DATABASE_URL"),
              URL(string: databaseURL)?.lastPathComponent == "swiftregistry_test_swiftpm_live_" + runID else {
            throw Abort(.badRequest)
        }
        let certificate = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_TLS_CERT"))
        let privateKey = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_TLS_KEY"))
        let app = try await Application.make(.testing)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("package")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        defer { try? FileManager.default.removeItem(at: root) }
        var ownsSchema = false
        var createdToken: Token?
        do {
            try await configure(app)
            struct Count: Decodable { let count: Int }
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let tables = try await sql.raw("SELECT count(*) AS count FROM information_schema.tables WHERE table_schema = 'public'").first(decoding: Count.self)
            guard tables?.count == 0 else { throw Abort(.conflict) }
            ownsSchema = true
            try await app.autoMigrate()
            let organization = try Organization(name: "SwiftPM fixture", slug: "swiftpm-fixture")
            try await organization.create(on: app.db)
            let hasher = try XCTUnwrap(app.tokenHasher)
            let plaintext = hasher.generate().plaintext
            let token = try Token(organizationID: organization.requireID(), name: "fixture",
                                  tokenHash: hasher.hash(plaintext), scopes: [.packageRead, .packagePublish])
            try await token.create(on: app.db)
            createdToken = token
            let artifacts = InMemoryArtifactStore()
            app.artifactStoreFactory = { _ in artifacts }
            app.http.server.configuration.tlsConfiguration = .makeServerConfiguration(
                certificateChain: try NIOSSLCertificate.fromPEMFile(certificate).map { .certificate($0) },
                privateKey: .privateKey(try NIOSSLPrivateKey(file: privateKey, format: .pem)))
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            XCTAssertNotNil(app.http.server.shared.configuration.tlsConfiguration)
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            let baseURL = "https://127.0.0.1:\(port)"
            app.registryBaseURL = baseURL
            try "// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: \"MyPackage\", products: [.library(name: \"MyPackage\", targets: [\"MyPackage\"])], targets: [.target(name: \"MyPackage\")])\n".write(to: directory.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
            let sources = directory.appendingPathComponent("Sources/MyPackage")
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try "public let answer = 42\n".write(to: sources.appendingPathComponent("MyPackage.swift"), atomically: true, encoding: .utf8)
            let config = root.appendingPathComponent("config")
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
            let auth = try JSONSerialization.data(withJSONObject: ["version": 1, "registries": [:], "authentication": ["127.0.0.1:\(port)": ["type": "token"]]])
            try auth.write(to: config.appendingPathComponent("registries.json"))
            let netrc = root.appendingPathComponent("fixture.netrc")
            try "machine 127.0.0.1 login token password \(plaintext)\n".write(to: netrc, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: netrc.path)
            let status = try await Task.detached {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.currentDirectoryURL = directory
                process.arguments = ["swift", "package-registry", "--package-path", directory.path,
                                     "--netrc-file", netrc.path, "--config-path", root.appendingPathComponent("config").path,
                                     "--security-path", root.appendingPathComponent("security").path,
                                     "publish", "fixture.MyPackage", "1.0.0", "--url", baseURL]
                // SwiftPM diagnostics may contain credentials; assert only the exit status.
                let output = Pipe()
                process.standardOutput = output
                process.standardError = output
                try process.run()
                let bytes = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let diagnostic = String(decoding: bytes, as: UTF8.self).lowercased()
                let category = ["wrong version number", "self-signed", "certificate verify failed", "unknown ca", "handshake failure", "tlsv1 alert", "ssl peer certificate", "server certificate", "http/2", "git", "authentication", "insecure", "archive", "manifest", "400", "401", "403", "404", "409", "413", "415", "422", "429", "500", "503", "invalid url", "certificate", "ssl", "timeout", "connection"].first(where: diagnostic.contains) ?? "other"
                return (process.terminationStatus, category)
            }.value
            XCTAssertEqual(status.0, 0, "Real SwiftPM publish must succeed; diagnostic category: \(status.1)")
            let releases = try await Release.query(on: app.db).count()
            XCTAssertEqual(releases, 1)
            try await app.test(.GET, "fixture/mypackage/1.0.0", headers: ["Accept": "application/vnd.swift.registry.v1+json"]) { response async in
                XCTAssertEqual(response.status, .notFound)
            }
            try await app.test(.GET, "fixture/mypackage/1.0.0", headers: ["Accept": "application/vnd.swift.registry.v1+json", "Authorization": "Bearer \(plaintext)"]) { response async in
                XCTAssertEqual(response.status, .ok)
            }
            await app.server.shutdown()
            try await token.delete(on: app.db)
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            await app.server.shutdown()
            if ownsSchema {
                try? await createdToken?.delete(on: app.db)
                try? await app.autoRevert()
            }
            try? await app.asyncShutdown()
            throw error
        }
    }
}
