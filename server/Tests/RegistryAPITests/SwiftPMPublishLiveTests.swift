import XCTVapor
import Fluent
import SQLKit
import NIOSSL
import NIOCore
import RegistryCore
import Crypto
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import RegistryAPI

final class SwiftPMPublishLiveTests: XCTestCase {
    func testRangeOnEmptyRepresentationIsIgnored() {
        XCTAssertEqual(RegistryByteRange.parse("bytes=0-0", total: 0), .none)
    }

    func testRealSwiftPMPublishesPrivatePackage() async throws {
        try await publishPrivatePackage(signed: false)
    }

    func testRealSwiftPMPublishesSignedPrivatePackage() async throws {
        try await publishPrivatePackage(signed: true)
    }

    func testRealGitHubOIDCExchangePublishesThroughNativeSwiftPM() async throws {
        guard Environment.get("RUN_SWIFTPM_TRUSTED_OIDC_LIVE_TESTS") == "1" else {
            throw XCTSkip("GitHub OIDC requires the isolated workflow fixture.")
        }
        let run = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_RUN_ID"))
        let repository = try XCTUnwrap(Environment.get("GITHUB_REPOSITORY"))
        let ref = try XCTUnwrap(Environment.get("GITHUB_REF"))
        let workflow = try XCTUnwrap(Environment.get("GITHUB_WORKFLOW_REF"))
        guard repository == "object-so/swiftregistry-io", ref == "refs/heads/feature/602-trusted-publisher-claims",
              workflow == "\(repository)/.github/workflows/minio-artifact.yml@\(ref)",
              Environment.get("GITHUB_EVENT_NAME") == "workflow_dispatch",
              Environment.get("GITHUB_JOB") == "trusted-oidc-fixture",
              Environment.get("TRUSTED_PUBLISHING_ENABLED") == "true",
              run.utf8.count == 16, run.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              URL(string: Environment.get("DATABASE_URL") ?? "")?.lastPathComponent == "swiftregistry_test_swiftpm_live_" + run,
              Environment.get("S3_ENDPOINT") == "http://minio:9000",
              Environment.get("S3_BUCKET_ARTIFACTS") == "swiftpm-live-" + run else { throw Abort(.badRequest) }
        let cert = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_TLS_CERT"))
        let privateKey = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_TLS_KEY"))
        let app = try await Application.make(.testing)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        var ownsSchema = false
        do {
            try await configure(app)
            let sql = try PublishJobs.sql(app.db)
            let table = try await sql.raw("SELECT count(*) AS count FROM information_schema.tables WHERE table_schema = 'public'").first()
            guard try XCTUnwrap(table).decode(column: "count", as: Int.self) == 0 else { throw Abort(.conflict) }
            ownsSchema = true
            try await app.autoMigrate()
            XCTAssertNotNil(app.trustedPublishingKeys)
            XCTAssertNotNil(app.artifactStoreFactory)
            let organization = try Organization(name: "OIDC fixture", slug: "oidc-fixture")
            try await organization.create(on: app.db)
            let organizationID = try organization.requireID()
            let at = Date()
            try await OrganizationSubscription(organizationID: organizationID, tier: .pro, customerKey: UUID().uuidString,
                currentPeriodStart: at, currentPeriodEnd: at.addingTimeInterval(3600)).create(on: app.db)
            let scope = PackageScope(organizationID: organizationID, scope: try Scope("fixture"))
            try await scope.create(on: app.db)
            let package = try RegistryCore.Package(scopeID: scope.requireID(), name: PackageName("oidctool"), visibility: .private)
            try await package.create(on: app.db)
            let packageID = try package.requireID()

            app.http.server.configuration.tlsConfiguration = .makeServerConfiguration(
                certificateChain: try NIOSSLCertificate.fromPEMFile(cert).map { .certificate($0) },
                privateKey: .privateKey(try NIOSSLPrivateKey(file: privateKey, format: .pem)))
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let base = "https://127.0.0.1:\(try XCTUnwrap(app.http.server.shared.localAddress?.port))"
            app.registryBaseURL = base
            let id = UUID(), endpoint = base + "/api/publish/trusted/\(id.uuidString.lowercased())/exchange"
            let repositoryID = try XCTUnwrap(Environment.get("GITHUB_REPOSITORY_ID"))
            let ownerID = try XCTUnwrap(Environment.get("GITHUB_REPOSITORY_OWNER_ID"))
            // The fixture repository uses GitHub's immutable subject format.
            let subject = "repo:object-so@\(ownerID)/swiftregistry-io@\(repositoryID):ref:\(ref)"
            let policy = GitHubTrustedPublishing(audience: endpoint, subject: subject,
                repositoryID: repositoryID, repositoryOwnerID: ownerID,
                workflowRef: workflow, ref: ref, refType: "branch", event: "workflow_dispatch", environment: nil,
                runnerEnvironment: "self-hosted")
            try policy.validateRegistration()
            let policyJSON = String(decoding: try JSONEncoder().encode(policy), as: UTF8.self)
            try await sql.raw("""
                INSERT INTO trusted_publisher_registrations (id, organization_id, package_id, policy_json)
                VALUES (\(bind: id), \(bind: organizationID), \(bind: packageID), \(bind: policyJSON))
                """).run()

            let session = URLSession(configuration: .ephemeral, delegate: NoFixtureRedirects(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let wrong = try await githubFixtureToken(audience: endpoint + "/wrong", session: session)
            let wrongResult = try await exchangeFixtureToken(wrong, endpoint: endpoint, session: session)
            XCTAssertEqual(wrongResult.status, 401)
            let oidc = try await githubFixtureToken(audience: endpoint, session: session)
            let issued = try await exchangeFixtureToken(oidc, endpoint: endpoint, session: session)
            guard issued.status == 200 else { throw Abort(.failedDependency, reason: "GitHub token exchange status \(issued.status)") }
            struct Credential: Decodable { let token: String }
            let credential = try JSONDecoder().decode(Credential.self, from: issued.body)
            let replay = try await exchangeFixtureToken(oidc, endpoint: endpoint, session: session)
            XCTAssertEqual(replay.status, 401)

            let directory = root.appendingPathComponent("package"), config = root.appendingPathComponent("config")
            let source = directory.appendingPathComponent("Sources/OIDCTool")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
            try """
                // swift-tools-version:6.0
                import PackageDescription
                let package = Package(name: "OIDCTool", targets: [.target(name: "OIDCTool")])

                """.write(to: directory.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
            try "public let fixture = 42\n".write(to: source.appendingPathComponent("Fixture.swift"), atomically: true, encoding: .utf8)
            let auth = try JSONSerialization.data(withJSONObject: ["version": 1, "registries": ["fixture": ["url": base]]])
            try auth.write(to: config.appendingPathComponent("registries.json"))
            let netrc = root.appendingPathComponent("registry.netrc"), tokenFile = root.appendingPathComponent("token")
            try Data().write(to: netrc)
            try Data(credential.token.utf8).write(to: tokenFile)
            for path in [netrc.path, tokenFile.path] {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            }
            let login = try await runSwift("package-registry", arguments: ["login", base, "--token-file", tokenFile.path, "--no-confirm"],
                directory: directory, root: root, netrc: netrc)
            try FileManager.default.removeItem(at: tokenFile)
            guard login.status == 0 else { throw Abort(.failedDependency, reason: "SwiftPM login category: \(login.category)") }
            let wrongVersion = try await runSwift("package-registry", arguments: ["publish", "fixture.OIDCTool", "1.0.1", "--url", base],
                directory: directory, root: root, netrc: netrc)
            XCTAssertNotEqual(wrongVersion.status, 0)
            let published = try await runSwift("package-registry", arguments: ["publish", "fixture.OIDCTool", "1.0.0", "--url", base],
                directory: directory, root: root, netrc: netrc)
            guard published.status == 0 else { throw Abort(.failedDependency, reason: "SwiftPM publish category: \(published.category)") }
            if try await Release.query(on: app.db).count() == 0 {
                try await runPublishWorker(app, allowTrustedPublishing: true)
            }
            let versions = try await Release.query(on: app.db).all().map(\.version)
            XCTAssertEqual(versions, ["1.0.0"])
            try await app.test(.GET, "fixture/oidctool/1.0.0", headers: [
                "Accept": "application/vnd.swift.registry.v1+json", "Authorization": "Bearer \(credential.token)",
            ]) { response async in XCTAssertEqual(response.status, .notFound) }

            await app.server.shutdown()
            try await app.autoRevert()
            try await app.asyncShutdown()
        } catch {
            await app.server.shutdown()
            if ownsSchema { try? await app.autoRevert() }
            try? await app.asyncShutdown()
            throw error
        }
    }

    private final class NoFixtureRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private func githubFixtureToken(audience: String, session: URLSession) async throws -> String {
        let endpoint = try XCTUnwrap(Environment.get("ACTIONS_ID_TOKEN_REQUEST_URL"))
        let bearer = try XCTUnwrap(Environment.get("ACTIONS_ID_TOKEN_REQUEST_TOKEN"))
        guard var url = URLComponents(string: endpoint), url.scheme == "https",
              let host = url.host?.lowercased(), host.hasSuffix(".actions.githubusercontent.com"),
              url.user == nil, url.password == nil, url.fragment == nil else { throw Abort(.badRequest) }
        url.queryItems = (url.queryItems ?? []).filter { $0.name != "audience" } + [.init(name: "audience", value: audience)]
        var request = URLRequest(url: try XCTUnwrap(url.url))
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        let (bytes, response) = try await session.data(for: request)
        struct TokenResponse: Decodable { let value: String }
        guard (response as? HTTPURLResponse)?.statusCode == 200, bytes.count <= 65_536,
              let token = try? JSONDecoder().decode(TokenResponse.self, from: bytes).value,
              !token.isEmpty else { throw Abort(.failedDependency, reason: "GitHub OIDC request failed") }
        return token
    }

    private func exchangeFixtureToken(_ token: String, endpoint: String, session: URLSession) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: try XCTUnwrap(URL(string: endpoint)))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"scope":"fixture","name":"oidctool","version":"1.0.0"}"#.utf8)
        request.timeoutInterval = 20
        let (bytes, response) = try await session.data(for: request)
        let status = try XCTUnwrap((response as? HTTPURLResponse)?.statusCode)
        return (status, bytes)
    }

    func testRealSwiftPMRechecksSupplyChainPolicyAfterBaseline() async throws {
        try await publishPrivatePackage(signed: false, verifySupplyChain: true)
    }

    private func publishPrivatePackage(signed: Bool, verifySupplyChain: Bool = false) async throws {
        guard Environment.get("RUN_SWIFTPM_LIVE_TESTS") == "1" else {
            throw XCTSkip("Real SwiftPM requires an isolated test container and dedicated database.")
        }
        let runID = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_RUN_ID"))
        guard runID.count == 16, runID.utf8.allSatisfy({ (97...102).contains($0) || (48...57).contains($0) }),
              let databaseURL = Environment.get("DATABASE_URL"),
              URL(string: databaseURL)?.lastPathComponent == "swiftregistry_test_swiftpm_live_" + runID,
              Environment.get("RUN_S3_INTEGRATION_TESTS") == "1",
              Environment.get("S3_ENDPOINT") != nil, Environment.get("S3_BUCKET_ARTIFACTS") != nil else {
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
            let organizationID = try organization.requireID()
            var signingArguments: [String] = []
            var signingPolicy = ["onUnsigned": "warn"]
            if signed {
                let ca = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_SIGNING_CA"))
                let leaf = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_SIGNING_LEAF"))
                let key = try XCTUnwrap(Environment.get("SWIFTPM_LIVE_SIGNING_KEY"))
                let trustRoot = try TrustRoot(name: "SwiftPM fixture publisher", pemEncoded: String(contentsOfFile: ca, encoding: .utf8))
                try await SigningTrustRootRecord(organizationID: organizationID, root: trustRoot).create(on: app.db)
                let trusted = root.appendingPathComponent("package-signing-roots")
                try FileManager.default.createDirectory(at: trusted, withIntermediateDirectories: false)
                try Data(trustRoot.derEncoded).write(to: trusted.appendingPathComponent("fixture.der"))
                signingPolicy = ["onUnsigned": "error", "onUntrustedCertificate": "error", "trustedRootCertificatesPath": trusted.path]
                signingArguments = ["--private-key-path", key, "--cert-chain-paths", leaf]
            }
            let now = Date()
            try await OrganizationSubscription(organizationID: organizationID, tier: .pro,
                customerKey: UUID().uuidString, currentPeriodStart: now,
                currentPeriodEnd: now.addingTimeInterval(86_400)).create(on: app.db)
            let scope = PackageScope(organizationID: organizationID, scope: try Scope("fixture"))
            try await scope.create(on: app.db)
            let scopeID = try scope.requireID()
            let package = RegistryCore.Package(scopeID: scopeID, name: try PackageName("mypackage"))
            try await package.create(on: app.db)
            try await TokenPackageAccess(organizationID: organizationID, scopeID: scopeID,
                packageID: package.requireID(), tokenID: token.requireID(), permission: .publish).create(on: app.db)
            XCTAssertNotNil(app.artifactStoreFactory, "Real S3 storage must be configured")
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
            let auth = try JSONSerialization.data(withJSONObject: ["version": 1, "registries": ["fixture": ["url": baseURL]], "security": ["default": ["signing": signingPolicy]]])
            try auth.write(to: config.appendingPathComponent("registries.json"))
            let netrc = root.appendingPathComponent("fixture.netrc")
            try Data().write(to: netrc)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: netrc.path)
            let tokenFile = root.appendingPathComponent("login-token")
            try plaintext.write(to: tokenFile, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)
            let login = try await runSwift("package-registry",
                                           arguments: ["login", baseURL, "--token-file", tokenFile.path, "--no-confirm"],
                                           directory: directory, root: root, netrc: netrc)
            try FileManager.default.removeItem(at: tokenFile)
            guard login.0 == 0 else {
                XCTFail("Real SwiftPM login must succeed; diagnostic category: \(login.1)")
                throw Abort(.unauthorized)
            }
            let status = try await runSwift("package-registry", arguments: ["publish", "fixture.MyPackage", "1.0.0", "--url", baseURL] + signingArguments, directory: directory, root: root, netrc: netrc)
            guard status.0 == 0 else {
                XCTFail("Real SwiftPM publish must succeed; diagnostic category: \(status.1)")
                throw Abort(.failedDependency)
            }
            // SwiftPM may return after the registry accepts an asynchronous upload.
            if try await Release.query(on: app.db).count() == 0 {
                let jobs = try await PublishJob.query(on: app.db).all()
                let job = try XCTUnwrap(jobs.first, "SwiftPM returned success without a queued or published release")
                XCTAssertEqual(jobs.count, 1)
                XCTAssertEqual(job.state, "queued")
                XCTAssertTrue(job.ready)
                try await runPublishWorker(app)
            }
            let releases = try await Release.query(on: app.db).count()
            guard releases == 1 else {
                XCTFail("SwiftPM publication must persist exactly one release")
                throw Abort(.failedDependency)
            }
            let signatures = try await ReleaseSignatureRecord.query(on: app.db).all()
            XCTAssertEqual(signatures.count, signed ? 1 : 0)
            if signed {
                let signature = try XCTUnwrap(signatures.first)
                XCTAssertEqual(signature.format, "cms-1.0.0")
                XCTAssertFalse(signature.archiveSignature.isEmpty)
            }
            try await app.test(.GET, "fixture/mypackage/1.0.0", headers: ["Accept": "application/vnd.swift.registry.v1+json"]) { response async in
                XCTAssertEqual(response.status, .notFound)
            }
            try await app.test(.GET, "fixture/mypackage/1.0.0", headers: ["Accept": "application/vnd.swift.registry.v1+json", "Authorization": "Bearer \(plaintext)"]) { response async in
                XCTAssertEqual(response.status, .ok)
            }
            let artifact = try await Artifact.query(on: app.db).first()
            let publishedArtifact = try XCTUnwrap(artifact)
            let checksum = publishedArtifact.checksum

            if verifySupplyChain {
                let policyPackage = try package.requireID()
                try await sql.raw("""
                    INSERT INTO package_supply_chain_policies (package_id, mode, max_age_seconds, reject_advisories, prohibited_licenses)
                    VALUES (\(bind: policyPackage), 'enforce', 3600, true, ARRAY[]::text[])
                    """).run()
                let arguments = ["publish", "fixture.MyPackage", "1.0.2", "--url", baseURL] + signingArguments
                let enforced = try await runSwift("package-registry", arguments: arguments, directory: directory, root: root, netrc: netrc)
                if let job = try await PublishJob.query(on: app.db).filter(\.$version == "1.0.2").first(), job.state == "queued" {
                    try await runPublishWorker(app)
                    let blocked = try await PublishJob.find(job.requireID(), on: app.db)
                    let problem = try XCTUnwrap(blocked?.problemJSON)
                    XCTAssertEqual(try JSONDecoder().decode(RegistryProblem.self, from: Data(problem.utf8)).status, 409)
                } else {
                    XCTAssertNotEqual(enforced.status, 0)
                }
                let held = try await Release.query(on: app.db).filter(\.$version == "1.0.2").count()
                XCTAssertEqual(held, 0)

                try await sql.raw("UPDATE package_supply_chain_policies SET mode = 'warn' WHERE package_id = \(bind: policyPackage)").run()
                let warning = try await runSwift("package-registry", arguments: arguments, directory: directory, root: root, netrc: netrc)
                XCTAssertEqual(warning.status, 0, warning.category)
                if try await Release.query(on: app.db).filter(\.$version == "1.0.2").count() == 0 {
                    try await runPublishWorker(app)
                }
                let admitted = try await Release.query(on: app.db).filter(\.$version == "1.0.2").count()
                XCTAssertEqual(admitted, 1)
                let audits = try await AuditEvent.query(on: app.db)
                    .filter(\.$action == "publish.supply_chain_policy.evaluated")
                    .filter(\.$subject == "fixture/mypackage@1.0.2").all()
                XCTAssertEqual(Set(audits.map(\.outcome)), [.denied, .warning])
                let headers: HTTPHeaders = ["Accept": "application/vnd.swift.registry.v1+json", "Authorization": "Bearer " + plaintext]
                for (version, expected) in [("1.0.0", nil), ("1.0.2", "warn")] as [(String, String?)] {
                    try await app.test(.GET, "fixture/mypackage/" + version + "?include=supply-chain", headers: headers) { response async throws in
                        XCTAssertEqual(response.status, .ok)
                        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any])
                        let summary = try XCTUnwrap(json["supplyChain"] as? [String: Any])
                        let decision = (summary["policyEvaluation"] as? [String: Any])?["decision"] as? String
                        XCTAssertEqual(decision, expected)
                    }
                }
                await app.server.shutdown()
                try await token.delete(on: app.db)
                try await app.autoRevert()
                try await app.asyncShutdown()
                return
            }

            let actualSize = publishedArtifact.byteSize
            let quotaScope = PackageScope(organizationID: organizationID, scope: try Scope("quota-fixture"))
            try await quotaScope.create(on: app.db)
            let quotaPackage = RegistryCore.Package(scopeID: try quotaScope.requireID(), name: try PackageName("storage"))
            try await quotaPackage.create(on: app.db)
            let quotaRelease = Release(packageID: try quotaPackage.requireID(), version: try SemanticVersion("1.0.0"))
            try await quotaRelease.create(on: app.db)
            try await Artifact(releaseID: quotaRelease.requireID(), kind: .sourceArchive, checksum: checksum,
                               byteSize: Int(XCTUnwrap(PlanTier.pro.limits.storageBytes)),
                               storageKey: "quota-fixture/storage/test-accounting-only.zip").create(on: app.db)
            let blocked = try await runSwift("package-registry",
                                              arguments: ["publish", "fixture.MyPackage", "1.0.1", "--url", baseURL] + signingArguments,
                                              directory: directory, root: root, netrc: netrc)
            let queuedLimitCheck = try await PublishJob.query(on: app.db).filter(\.$version == "1.0.1").first()
            if let job = queuedLimitCheck {
                XCTAssertEqual(blocked.status, 0, "Native SwiftPM reports successful queue acceptance")
                XCTAssertEqual(job.state, "queued")
                XCTAssertTrue(job.ready)
                try await runPublishWorker(app)

                let id = try job.requireID().uuidString.lowercased()
                let url = try XCTUnwrap(URL(string: "\(baseURL)/publish-jobs/\(id)"))
                var request = URLRequest(url: url)
                request.setValue("Bearer " + plaintext, forHTTPHeaderField: "Authorization")
                let session = URLSession(configuration: .ephemeral)
                defer { session.finishTasksAndInvalidate() }
                let (data, rawResponse) = try await session.data(for: request)
                let response = try XCTUnwrap(rawResponse as? HTTPURLResponse)
                XCTAssertEqual(response.statusCode, 403)
                let problem = try JSONDecoder().decode(RegistryProblem.self, from: data)
                XCTAssertEqual(problem.status, 403)
                XCTAssertEqual(problem.detail, "요금제 한도")
            } else {
                XCTAssertNotEqual(blocked.status, 0, "A synchronous publish over the plan storage limit must fail")
                XCTAssertEqual(blocked.category, "plan limit")
            }
            let packageID = try package.requireID()
            let releaseCountAfterDenial = try await Release.query(on: app.db).filter(\.$package.$id == packageID).count()
            XCTAssertEqual(releaseCountAfterDenial, 1)

            try await assertArchiveRangeResponses(baseURL, token: plaintext, byteSize: publishedArtifact.byteSize)
            try await app.test(.GET, "fixture/mypackage/1.0.0.zip", headers: ["Authorization": "Bearer \(plaintext)"]) { response async in
                XCTAssertEqual(response.status, .ok)
                let bytes = Data(response.body.readableBytesView)
                XCTAssertFalse(bytes.isEmpty)
                let digest = SHA256.hash(data: bytes)
                XCTAssertEqual(digest.map { String(format: "%02x", $0) }.joined(), checksum)
                XCTAssertEqual(response.headers.first(name: "Digest"), "sha-256=\(Data(digest).base64EncodedString())")
            }
            let anonymousResults = try await search(baseURL, token: nil)
            XCTAssertTrue(anonymousResults.isEmpty)
            let privateResults = try await search(baseURL, token: plaintext)
            let consumer = try makeConsumer(root: root, results: privateResults)
            try await resolveAndRun(consumer, root: root, netrc: netrc, checksum: checksum)
            if signed {
                let trusted = root.appendingPathComponent("package-signing-roots/fixture.der")
                let certificate = try Data(contentsOf: trusted)
                try FileManager.default.removeItem(at: trusted)
                let isolated = root.appendingPathComponent("fresh-consumer")
                try FileManager.default.createDirectory(at: isolated, withIntermediateDirectories: false)
                try FileManager.default.copyItem(at: config, to: isolated.appendingPathComponent("config"))
                let untrustedConsumer = try makeConsumer(root: isolated, results: privateResults)
                let rejected = try await runSwift("package", arguments: ["resolve"], directory: untrustedConsumer, root: isolated, netrc: netrc)
                XCTAssertNotEqual(rejected.0, 0, "A fresh consumer must reject the untrusted signing certificate")
                XCTAssertEqual(rejected.1, "untrusted")
                XCTAssertFalse(FileManager.default.fileExists(atPath: untrustedConsumer.appendingPathComponent("Package.resolved").path))

                let lock = consumer.appendingPathComponent("Package.resolved")
                let previousLock = try Data(contentsOf: lock)
                let main = consumer.appendingPathComponent("Sources/Consumer/main.swift")
                try "import MyPackage\nprecondition(answer + 2 == 44)\n".write(to: main, atomically: true, encoding: .utf8)
                let rebuilt = try await runSwift("run", arguments: ["--disable-automatic-resolution", "Consumer"],
                                                 directory: consumer, root: root, netrc: netrc)
                XCTAssertEqual(rebuilt.status, 0, "Previously resolved source remains available to the local build")
                XCTAssertEqual(try Data(contentsOf: lock), previousLock)

                try certificate.write(to: trusted, options: .withoutOverwriting)
                try await resolveAndRun(untrustedConsumer, root: isolated, netrc: netrc, checksum: checksum)
            }

            let retryRoot = root.appendingPathComponent("interrupted")
            try FileManager.default.createDirectory(at: retryRoot, withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: config, to: retryRoot.appendingPathComponent("config"))
            let retryConsumer = try makeConsumer(root: retryRoot, results: privateResults)
            let healthyStorage = try XCTUnwrap(app.artifactStoreFactory)
            do {
                let fault = InterruptedArchive(byteCount: Int64(actualSize))
                app.artifactStoreFactory = { _ in fault }
                defer { app.artifactStoreFactory = healthyStorage }
                let incomplete = try await runSwift("package", arguments: ["resolve"], directory: retryConsumer, root: retryRoot, netrc: netrc)
                XCTAssertNotEqual(incomplete.status, 0, "An incomplete archive must not resolve")
                XCTAssertFalse(FileManager.default.fileExists(atPath: retryConsumer.appendingPathComponent("Package.resolved").path))
                let interruptedRequests = await fault.requests
                XCTAssertGreaterThan(interruptedRequests, 0, "The fresh consumer must reach the archive stream")

                let main = consumer.appendingPathComponent("Sources/Consumer/main.swift")
                try "import MyPackage\nprecondition(answer - 1 == 41)\n".write(to: main, atomically: true, encoding: .utf8)
                let rebuilt = try await runSwift("run", arguments: ["--disable-automatic-resolution", "Consumer"],
                                                 directory: consumer, root: root, netrc: netrc)
                XCTAssertEqual(rebuilt.status, 0, "A resolved workspace must rebuild with a cached source")
                let requestsAfterRebuild = await fault.requests
                XCTAssertEqual(requestsAfterRebuild, interruptedRequests)
            }
            try await resolveAndRun(retryConsumer, root: retryRoot, netrc: netrc, checksum: checksum)

            for expired in [true, false] {
                let state = expired ? "expired" : "revoked"
                token.expiresAt = expired ? Date().addingTimeInterval(-60) : nil
                token.revokedAt = expired ? nil : Date()
                try await token.update(on: app.db)
                let hidden = try await search(baseURL, token: plaintext)
                XCTAssertTrue(hidden.isEmpty, "Search must hide a private package from a \(state) token")

                let freshRoot = root.appendingPathComponent(state)
                try FileManager.default.createDirectory(at: freshRoot, withIntermediateDirectories: false)
                try FileManager.default.copyItem(at: config, to: freshRoot.appendingPathComponent("config"))
                let fresh = try makeConsumer(root: freshRoot, results: privateResults)
                let denied = try await runSwift("package", arguments: ["resolve"], directory: fresh, root: freshRoot, netrc: netrc)
                XCTAssertNotEqual(denied.status, 0, "A fresh consumer must reject a \(state) token")
                XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.appendingPathComponent("Package.resolved").path))

                let main = consumer.appendingPathComponent("Sources/Consumer/main.swift")
                try "import MyPackage\nprecondition(answer == 42)\n// token \(state)\n".write(to: main, atomically: true, encoding: .utf8)
                let rebuilt = try await runSwift("run", arguments: ["--disable-automatic-resolution", "Consumer"],
                                                 directory: consumer, root: root, netrc: netrc)
                XCTAssertEqual(rebuilt.status, 0, "An already resolved workspace should still build after its token is \(state)")
            }

            // Reuse the release under public visibility with a clean cache and no usable token.
            package.visibility = .public
            try await package.update(on: app.db)
            let publicRoot = root.appendingPathComponent("anonymous")
            let publicConfig = publicRoot.appendingPathComponent("config")
            try FileManager.default.createDirectory(at: publicConfig, withIntermediateDirectories: true)
            try auth.write(to: publicConfig.appendingPathComponent("registries.json"))
            let emptyNetrc = publicRoot.appendingPathComponent("empty.netrc")
            try Data().write(to: emptyNetrc)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: emptyNetrc.path)
            let publicResults = try await search(baseURL, token: nil)
            let publicConsumer = try makeConsumer(root: publicRoot, results: publicResults)
            try await resolveAndRun(publicConsumer, root: publicRoot, netrc: emptyNetrc, checksum: checksum)
            try await assertPublicSearchPagination(app, scopeID: scopeID, baseURL: baseURL)
            await app.server.shutdown()
            try await checkRegistryOutage(warm: publicConsumer, root: publicRoot, netrc: emptyNetrc, results: publicResults)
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

    private func runPublishWorker(_ app: Application, allowTrustedPublishing: Bool = false) async throws {
        let request = Request(application: app, method: .GET, url: "/", on: app.eventLoopGroup.next())
        let store = try XCTUnwrap(app.artifactStoreFactory?(request))
        let worker = AsyncPublishJob(database: app.db, store: store, limits: app.publishQueueLimits,
                                     allowTrustedPublishing: allowTrustedPublishing, registryCAProvider: app.registryCAProvider)
        try await app.db.transaction { tx in try await worker.run(tx) }
        try await worker.afterRun()
    }

    private func assertArchiveRangeResponses(_ baseURL: String, token: String, byteSize: Int) async throws {
        XCTAssertGreaterThan(byteSize, 1)
        let path = "/fixture/mypackage/1.0.0.zip"
        let url = try XCTUnwrap(URL(string: baseURL + path))
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/zip", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (partialData, partialResponse) = try await session.data(for: request)
        let partial = try XCTUnwrap(partialResponse as? HTTPURLResponse)
        XCTAssertEqual(partial.statusCode, 206)
        XCTAssertEqual(partial.value(forHTTPHeaderField: "Content-Range"), "bytes 0-0/\(byteSize)")
        XCTAssertEqual(partialData.count, 1)

        request.setValue("bytes=\(byteSize)-", forHTTPHeaderField: "Range")
        let (problemData, problemResponse) = try await session.data(for: request)
        let response = try XCTUnwrap(problemResponse as? HTTPURLResponse)
        XCTAssertEqual(response.statusCode, 416)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Range"), "bytes */\(byteSize)")
        XCTAssertEqual(response.value(forHTTPHeaderField: "Accept-Ranges"), "bytes")
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Type"), "application/problem+json")
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Version"), "1")
        let problem = try JSONDecoder().decode(RegistryProblem.self, from: problemData)
        XCTAssertEqual(problem.status, 416)
        XCTAssertEqual(problem.instance, path)

        request.httpMethod = "HEAD"
        let (headData, headResponse) = try await session.data(for: request)
        let head = try XCTUnwrap(headResponse as? HTTPURLResponse)
        XCTAssertEqual(head.statusCode, 200, "HEAD must ignore Range")
        XCTAssertNil(head.value(forHTTPHeaderField: "Content-Range"))
        XCTAssertTrue(headData.isEmpty)
    }

    private func assertPublicSearchPagination(_ app: Application, scopeID: UUID, baseURL: String) async throws {
        for name in ["mypackage-a", "mypackage-b"] {
            let package = RegistryCore.Package(scopeID: scopeID, name: try PackageName(name), visibility: .public)
            try await package.create(on: app.db)
            try await Release(packageID: package.requireID(), version: SemanticVersion("1.0.0")).create(on: app.db)
        }

        let pagePath = "/search?q=scope:fixture%20OR%20scope:elsewhere&limit=1&offset="
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var path = "\(pagePath)0"
        var seen: [String] = []
        for offset in 0..<3 {
            let url = try XCTUnwrap(URL(string: baseURL + path))
            var request = URLRequest(url: url)
            request.setValue("application/vnd.swift.registry.v1+json", forHTTPHeaderField: "Accept")
            let (data, rawResponse) = try await session.data(for: request)
            let response = try XCTUnwrap(rawResponse as? HTTPURLResponse)
            XCTAssertEqual(response.statusCode, 200)
            let page = try JSONDecoder().decode(SearchBody.self, from: data)
            XCTAssertEqual(page.offset, offset)
            XCTAssertEqual(page.limit, 1)
            XCTAssertEqual(page.total, 3)
            XCTAssertEqual(page.results.count, 1)
            seen += page.results.map(\.identity)

            let links = response.value(forHTTPHeaderField: "Link")
            if offset == 2 {
                XCTAssertNil(links)
            } else {
                let expected = "\(pagePath)\(offset + 1)"
                let link = try XCTUnwrap(links)
                XCTAssertEqual(link, "<\(pagePath)0>; rel=\"first\", <\(expected)>; rel=\"next\", <\(pagePath)2>; rel=\"last\"")
                path = expected
            }
        }
        XCTAssertEqual(seen, ["fixture.mypackage", "fixture.mypackage-a", "fixture.mypackage-b"])
    }

    private func search(_ baseURL: String, token: String?) async throws -> [SearchBody.Result] {
        let url = try XCTUnwrap(URL(string: baseURL + "/search?q=name%3Amypackage"))
        var request = URLRequest(url: url)
        request.setValue("application/vnd.swift.registry.v1+json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode(SearchBody.self, from: data).results
    }

    private func makeConsumer(root: URL, results: [SearchBody.Result]) throws -> URL {
        XCTAssertEqual(results.count, 1)
        let hit = try XCTUnwrap(results.first)
        let version = try XCTUnwrap(hit.latestVersion)
        guard hit.identity == "fixture.mypackage", version == "1.0.0" else {
            XCTFail("Search must return the published fixture and version")
            throw Abort(.failedDependency)
        }
        let consumer = root.appendingPathComponent("consumer")
        let consumerSources = consumer.appendingPathComponent("Sources/Consumer")
        try FileManager.default.createDirectory(at: consumerSources, withIntermediateDirectories: true)
        try "// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: \"Consumer\", dependencies: [.package(id: \"\(hit.identity)\", exact: \"\(version)\")], targets: [.executableTarget(name: \"Consumer\", dependencies: [.product(name: \"MyPackage\", package: \"\(hit.identity)\")])])\n".write(to: consumer.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try "import MyPackage\nprecondition(answer == 42)\n".write(to: consumerSources.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)
        return consumer
    }

    private func resolveAndRun(_ consumer: URL, root: URL, netrc: URL, checksum: String) async throws {
        let resolved = try await runSwift("package", arguments: ["--very-verbose", "resolve"], directory: consumer, root: root, netrc: netrc)
        XCTAssertEqual(resolved.0, 0, "Registry resolve must succeed; diagnostic category: \(resolved.1)")
        XCTAssertEqual(resolved.archiveChecksum, checksum, "SwiftPM must hash the downloaded release ZIP")
        let lock = try Data(contentsOf: consumer.appendingPathComponent("Package.resolved"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: lock) as? [String: Any])
        let pins = try XCTUnwrap(json["pins"] as? [[String: Any]])
        XCTAssertEqual(pins.count, 1)
        XCTAssertTrue((pins.first?["identity"] as? String)?.lowercased() == "fixture.mypackage")
        XCTAssertTrue(pins.first?["kind"] as? String == "registry")
        XCTAssertTrue((pins.first?["state"] as? [String: Any])?["version"] as? String == "1.0.0")
        let executed = try await runSwift("run", arguments: ["Consumer"], directory: consumer, root: root, netrc: netrc)
        XCTAssertEqual(executed.0, 0, "Consumer must build/run downloaded library; diagnostic category: \(executed.1)")
    }

    private actor InterruptedArchive: ArtifactStore {
        let byteCount: Int64
        private(set) var requests = 0

        init(byteCount: Int64) { self.byteCount = byteCount }

        func open(storageKey: String, range: ByteRange?) async throws -> ArtifactObject {
            requests += 1
            let stream = AsyncThrowingStream<ByteBuffer, any Error> { continuation in
                continuation.yield(ByteBuffer(string: "PK"))
                continuation.finish(throwing: ArtifactStoreError.storageUnavailable)
            }
            return ArtifactObject(stream: ArtifactByteStream(stream), byteCount: byteCount)
        }

        func put(storageKey: String, bytes: [UInt8], contentType: String) async throws {
            throw ArtifactStoreError.storageUnavailable
        }
    }

    private func checkRegistryOutage(warm: URL, root: URL, netrc: URL, results: [SearchBody.Result]) async throws {
        // Force a new compilation from the already-resolved dependency after the registry shuts down.
        let main = warm.appendingPathComponent("Sources/Consumer/main.swift")
        try "import MyPackage\nprecondition(answer + 1 == 43)\n".write(to: main, atomically: true, encoding: .utf8)
        let rebuilt = try await runSwift("run", arguments: ["--disable-automatic-resolution", "Consumer"],
                                         directory: warm, root: root, netrc: netrc)
        XCTAssertEqual(rebuilt.status, 0, "A complete resolved workspace should rebuild during an outage")

        let cold = root.appendingPathComponent("cold")
        try FileManager.default.createDirectory(at: cold, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: root.appendingPathComponent("config"), to: cold.appendingPathComponent("config"))
        let fresh = try makeConsumer(root: cold, results: results)
        let unavailable = try await runSwift("package", arguments: ["resolve"], directory: fresh, root: cold, netrc: netrc)
        XCTAssertNotEqual(unavailable.status, 0, "A fresh consumer needs registry access")
        XCTAssertEqual(unavailable.category, "registry unavailable")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.appendingPathComponent("Package.resolved").path))
    }

    private func runSwift(_ command: String, arguments: [String], directory: URL, root: URL, netrc: URL) async throws -> (status: Int32, category: String, archiveChecksum: String?) {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.currentDirectoryURL = directory
            process.environment = ProcessInfo.processInfo.environment.filter {
                !$0.key.hasPrefix("ACTIONS_ID_TOKEN_REQUEST_")
            }
            process.arguments = ["swift", command, "--package-path", directory.path,
                                 "--netrc-file", netrc.path, "--config-path", root.appendingPathComponent("config").path,
                                 "--security-path", root.appendingPathComponent("security").path,
                                 "--cache-path", root.appendingPathComponent("cache").path] + arguments
            // Keep raw diagnostics private. SwiftPM 6.1 reports its hash of the downloaded ZIP before extraction.
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let diagnostic = String(decoding: bytes, as: UTF8.self).lowercased()
            if diagnostic.contains("요금제 한도") {
                return (process.terminationStatus, "plan limit", nil)
            }
            if diagnostic.contains("the signer ") && diagnostic.contains(" is not trusted") {
                return (process.terminationStatus, "untrusted", nil)
            }
            if ["connection refused", "failed to connect", "couldn't connect", "could not connect", "couldn’t connect"].contains(where: diagnostic.contains) {
                return (process.terminationStatus, "registry unavailable", nil)
            }
            let category = ["wrong version number", "self-signed", "certificate verify failed", "unknown ca", "handshake failure", "tlsv1 alert", "ssl peer certificate", "server certificate", "http/2", "git", "authentication", "insecure", "archive", "manifest", "400", "401", "403", "404", "409", "413", "415", "422", "429", "500", "503", "invalid url", "certificate", "ssl", "timeout", "connection"].first(where: diagnostic.contains) ?? "other"
            let archiveChecksum = diagnostic.firstMatch(of: /performing tofu checks on fixture\.mypackage 1\.0\.0 source archive \(checksum: '([0-9a-f]{64})'/)
            return (process.terminationStatus, category, archiveChecksum.map { String($0.1) })
        }.value
    }
}
