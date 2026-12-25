import Foundation
import RegistryCore
import Testing
#if os(macOS)
import Darwin
#endif

struct CLIBoundaryTests {
    @Test func loginSelectsTokenSourceAndLogoutPreservesOtherCredentials() throws {
        let fixture = try CLIFixture()
        let netrc = fixture.root.appendingPathComponent("netrc")
        let config = fixture.root.appendingPathComponent("registries.json")
        try Data("machine other.invalid login token password other-fixture\n".utf8).write(to: netrc)
        try Data(#"{"authentication":{"other.invalid":{"type":"token"}},"registries":{},"version":1}"#.utf8).write(to: config)
        let host = "registry.invalid"
        let options = ["--registry", "https://\(host):8443", "--netrc", netrc.path, "--swiftpm-config", config.path]
        let fakeEnvironment = ["SWIFTREGISTRY_TOKEN": "env-fixture"]
        let credentials = NetrcFile(path: netrc.path)

        let fromEnv = try fixture.run(["login"] + options, environment: fakeEnvironment, input: Data("unused\n".utf8))
        try #require(fromEnv.code == 0, "\(fromEnv.output)")
        #expect(credentials.password(forMachine: host) == "env-fixture")
        #expect(!fromEnv.output.contains("env-fixture"))

        let fromStdin = try fixture.run(["login", "--token-stdin"] + options, environment: fakeEnvironment,
                                        input: Data("  stdin-fixture\n".utf8))
        try #require(fromStdin.code == 0, "\(fromStdin.output)")
        #expect(credentials.password(forMachine: host) == "stdin-fixture")
        #expect(!fromStdin.output.contains("stdin-fixture"))
        #expect(!fromStdin.output.contains("env-fixture"))
        #expect(try permissions(netrc) == 0o600)
        let configured = try authentication(in: config)
        #expect(configured["registry.invalid:8443"]?["type"] == "token")

        let empty = try fixture.run(["login", "--token-stdin"] + options, environment: fakeEnvironment,
                                     input: Data(" \n".utf8))
        expectFailure(empty, code: 64, message: "토큰이 비어 있습니다")
        #expect(credentials.password(forMachine: host) == "stdin-fixture")

        let logout = try fixture.run(["logout"] + options)
        try #require(logout.code == 0, "\(logout.output)")
        #expect(credentials.password(forMachine: host) == nil)
        #expect(credentials.password(forMachine: "other.invalid") == "other-fixture")
        let remaining = try authentication(in: config)
        #expect(remaining["registry.invalid:8443"] == nil)
        #expect(remaining["other.invalid"]?["type"] == "token")
    }

    @Test func mirrorCommandsApplyOnlyOnRequestAndDoctorIsReadOnly() throws {
        let fixture = try CLIFixture()
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: fixture.root.appendingPathComponent("Package.swift"))
        let child = fixture.root.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        let path = ["--path", child.path]
        let target = fixture.root.appendingPathComponent(".swiftpm/configuration/mirrors.json")
        let add = ["mirror", "add"] + path + ["--original", "https://source.invalid/a/one", "--mirror", "acme.one"]
        let dryAdd = try fixture.run(add + ["--dry-run"])
        try #require(dryAdd.code == 0, "\(dryAdd.output)")
        #expect(!FileManager.default.fileExists(atPath: target.path))
        let appliedAdd = try fixture.run(add)
        try #require(appliedAdd.code == 0, "\(appliedAdd.output)")
        #expect(try mirrorMappings(in: target) == ["https://source.invalid/a/one": "acme.one"])
        let before = try Data(contentsOf: target)

        let source = fixture.root.appendingPathComponent("source.json")
        try Data(#"{"version":1,"object":[{"original":"https://source.invalid/a/two","mirror":"acme.two"}]}"#.utf8).write(to: source)
        let importCommand = ["mirror", "import"] + path + ["--from", source.path]
        let dryImport = try fixture.run(importCommand + ["--dry-run"])
        try #require(dryImport.code == 0, "\(dryImport.output)")
        #expect(try Data(contentsOf: target) == before)
        let appliedImport = try fixture.run(importCommand)
        try #require(appliedImport.code == 0, "\(appliedImport.output)")
        #expect(try mirrorMappings(in: target) == [
            "https://source.invalid/a/one": "acme.one",
            "https://source.invalid/a/two": "acme.two",
        ])

        let doctor = ["mirror", "doctor"] + path
        let healthy = try Data(contentsOf: target)
        let healthyResult = try fixture.run(doctor)
        #expect(healthyResult.code == 0, "\(healthyResult.output)")
        #expect(try Data(contentsOf: target) == healthy)
        let invalid = Data("{".utf8)
        try invalid.write(to: target)
        let invalidResult = try fixture.run(doctor)
        #expect(invalidResult.code == 1, "\(invalidResult.output)")
        #expect(try Data(contentsOf: target) == invalid)
    }

    @Test func resetPasswordRequiresEmailAndOrigin() throws {
        let fixture = try CLIFixture()
        let command = ["admin", "reset-password"]
        try expectFailure(fixture.run(command), code: 64, message: "Missing expected argument '--email")
        try expectFailure(fixture.run(command + ["--email", "owner@fixture.invalid"]), code: 64,
                          message: "APP_ORIGIN이 필요합니다.")
    }

    @Test func operatorSubcommandsValidateIDsAndDefaultToPlan() throws {
        let fixture = try CLIFixture()
        let output = fixture.root.appendingPathComponent("enrollment")
        let options = enrollmentOptions(output: output)
        let bootstrap = ["admin", "operator", "bootstrap"]
        let recover = ["admin", "operator", "recover"]
        let status = ["admin", "operator", "status"]
        try expectFailure(fixture.run(bootstrap + enrollmentOptions(output: output, requestID: "invalid")),
                          code: 64, message: "유효한 UUID가 필요합니다.")
        try expectFailure(fixture.run(recover + options), code: 64, message: "Missing expected argument '--operator-id")
        try expectFailure(fixture.run(recover + options + ["--operator-id", "invalid"]),
                          code: 64, message: "유효한 UUID가 필요합니다.")
        try expectFailure(fixture.run(status + ["--request-id", "invalid"]),
                          code: 64, message: "유효한 UUID가 필요합니다.")

        for arguments in [bootstrap + options, recover + options + ["--operator-id", UUID().uuidString]] {
            let plan = try fixture.run(arguments)
            #expect(plan.code == 0, "\(plan.output)")
            #expect(plan.output.contains("Plan only."))
            #expect(!FileManager.default.fileExists(atPath: output.path))
        }
    }

    @Test func readDeliveryStdinAcrossChunksAndEnforceByteLimit() throws {
        let fixture = try CLIFixture()
        let command = ["admin", "collect-download-deliveries", "--env", "testing"]
        try expectFailure(fixture.run(command + ["--execute"]), code: 64, message: "Unknown option '--execute'")
        let limit = 1_048_576
        let maximumLine = Data(("{}" + String(repeating: " ", count: limit - 2)).utf8)
        let result = try fixture.run(command, input: Data("{}\n\n".utf8) + maximumLine + Data("\n{}".utf8))
        #expect(result.code == 0, "\(result.output)")
        #expect(result.output.contains("Download deliveries recorded: 0. Previously recorded: 0."))

        let splitLine = Data(("{}" + String(repeating: " ", count: 65_536)).utf8)
        try expectFailure(fixture.run(command, input: splitLine + Data("\n\n{".utf8)),
                          code: 64, message: "Download delivery import failed at line 3.")
        // Offset the first row so the oversized row and its newline can arrive in the same chunk.
        try expectFailure(fixture.run(command, input: Data("{}\n".utf8) + maximumLine + Data(" \n".utf8)),
                          code: 64, message: "Download delivery log line exceeds the size limit.")
        try expectFailure(fixture.run(command, input: maximumLine + Data(" ".utf8)),
                          code: 64, message: "Download delivery log line exceeds the size limit.")
    }

    @Test func cutoverRejectsInvalidDatesAndExecutionWithoutEffectiveDate() throws {
        let fixture = try CLIFixture()
        let command = ["admin", "download-billing-cutover"]
        let since = ["--verified-since", "2026-01-01T00:00:00Z"]
        try expectFailure(fixture.run(command), code: 64, message: "Missing expected argument '--verified-since")
        try expectFailure(fixture.run(command + ["--verified-since", "2026-01-01T00:00:00+00:00"]),
                          code: 64, message: "Use an ISO 8601 UTC date ending with Z.")
        try expectFailure(fixture.run(command + since + ["--effective-at", "invalidZ"]),
                          code: 64, message: "Use an ISO 8601 UTC date ending with Z.")
        try expectFailure(fixture.run(command + since + ["--execute"]), code: 64,
                          message: "--effective-at is required with --execute.")
    }

    @Test func enrollmentRejectsMismatchedOriginAndUnsafeOutput() throws {
        let fixture = try CLIFixture()
        let parent = fixture.root.appendingPathComponent("shared")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o755])
        let output = parent.appendingPathComponent("enrollment")
        let command = ["admin", "operator", "bootstrap", "--execute"]
        // Using an unsafe parent distinguishes the origin check from reaching the filesystem guard.
        try expectFailure(fixture.run(command + enrollmentOptions(output: output, origin: "https://other.invalid")),
                          code: 1, message: "Error: configuration")
        try expectFailure(fixture.run(command + enrollmentOptions(output: output)),
                          code: 1, message: "Error: privateOutputRequired")
        #expect(!FileManager.default.fileExists(atPath: output.path))

        let existing = fixture.root.appendingPathComponent("existing")
        let sentinel = Data("preserve-fixture".utf8)
        try sentinel.write(to: existing)
        try expectFailure(fixture.run(command + enrollmentOptions(output: existing)),
                          code: 1, message: "Error: privateOutputRequired")
        #expect(try Data(contentsOf: existing) == sentinel)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1"))
    func enrollmentCreatesPrivateFileAndRemovesFailedRecoveryOutput() throws {
        let fixture = try CLIFixture()
        let database = try fixture.createDatabase()
        defer { fixture.dropDatabase() }
        let output = fixture.root.appendingPathComponent("enrollment")
        let requestID = UUID().uuidString
        let result = try fixture.run(["admin", "operator", "bootstrap", "--execute"]
                                     + enrollmentOptions(output: output, requestID: requestID),
                                     environment: database)
        try #require(result.code == 0, "\(result.output)")
        #expect(try permissions(output) == 0o600)
        let link = try String(contentsOf: output, encoding: .utf8).trimmingCharacters(in: .newlines)
        let prefix = "https://operator.invalid/ko/operator-invitation#token="
        #expect(link.hasPrefix(prefix) && link.count > prefix.count)
        #expect(!result.output.contains(link))
        #expect(!result.output.contains(String(link.dropFirst(prefix.count))))
        let status = try fixture.run(["admin", "operator", "status", "--request-id", requestID], environment: database)
        #expect(status.code == 0, "\(status.output)")
        #expect(status.output.contains("pending UV registration"))
        #expect(!status.output.contains(String(link.dropFirst(prefix.count))))

        let failed = fixture.root.appendingPathComponent("failed-recovery")
        let recover = ["admin", "operator", "recover", "--execute", "--operator-id", UUID().uuidString]
        try expectFailure(fixture.run(recover + enrollmentOptions(output: failed), environment: database),
                          code: 1, message: "Error: requestDenied")
        #expect(!FileManager.default.fileExists(atPath: failed.path))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1"))
    func cutoverReviewsByDefaultAndRejectsExecutionWithoutEvidence() throws {
        let fixture = try CLIFixture()
        let database = try fixture.createDatabase()
        defer { fixture.dropDatabase() }
        let future = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970:
            (floor(Date().timeIntervalSince1970 / 600) + 2) * 600))
        let command = ["admin", "download-billing-cutover", "--verified-since", "2026-01-01T00:00:00Z",
                       "--effective-at", future]
        let dryRun = try fixture.run(command, environment: database)
        #expect(dryRun.code == 0, "\(dryRun.output)")
        #expect(dryRun.output.contains("Readiness review only. No cutover was scheduled."))
        try expectFailure(fixture.run(command + ["--execute"], environment: database), code: 64,
                          message: "Cutover requires verified delivery evidence and a future aligned UTC boundary.")
    }

    private func enrollmentOptions(output: URL, requestID: String = UUID().uuidString,
                                   origin: String = "https://operator.invalid") -> [String] {
        ["--request-id", requestID, "--email", "operator@fixture.invalid", "--incident-id", "INC-FIXTURE",
         "--reason", "CLI boundary fixture", "--authority", "local fixture authority",
         "--output-file", output.path, "--expected-origin", origin]
    }

    private func permissions(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try #require(attributes[.posixPermissions] as? Int)
    }

    private func authentication(in file: URL) throws -> [String: [String: String]] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        let object = try #require(json as? [String: Any])
        return try #require(object["authentication"] as? [String: [String: String]])
    }

    private func mirrorMappings(in file: URL) throws -> [String: String] {
        struct MirrorFile: Decodable {
            struct Entry: Decodable {
                let original: String
                let mirror: String
            }
            let object: [Entry]
        }
        let entries = try JSONDecoder().decode(MirrorFile.self, from: Data(contentsOf: file)).object
        let mappings = Dictionary(entries.map { ($0.original, $0.mirror) }, uniquingKeysWith: { _, last in last })
        try #require(mappings.count == entries.count)
        return mappings
    }

    private func expectFailure(_ result: CLIFixture.Result, code: Int32, message: String,
                               sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(result.code == code, "\(result.output)", sourceLocation: sourceLocation)
        #expect(result.output.contains(message), "\(result.output)", sourceLocation: sourceLocation)
    }
}

private final class CLIFixture {
    struct Result {
        let output: String
        let code: Int32
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let databaseName = "cli_boundary_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// Creates and migrates a database of its own, because other suites revert the shared one.
    func createDatabase() throws -> [String: String] {
        let environment = ProcessInfo.processInfo.environment
        let raw = try #require(environment["DATABASE_URL"])
        var url = try #require(URLComponents(string: raw))
        let isCIService = environment["GITHUB_ACTIONS"] == "true" && url.host == "postgres"
            && url.port == 5432 && url.path.range(of: #"^/swiftregistry_ci_[0-9]+_[0-9]+$"#, options: .regularExpression) != nil
        try #require(isCIService || ["127.0.0.1", "localhost"].contains(url.host),
                     "DB integration was enabled without an approved disposable PostgreSQL endpoint.")
        try #require(postgresTool("createdb", server: url) == 0)
        do {
            url.path = "/" + databaseName
            let database = try ["DATABASE_URL": #require(url.string)]
            let migration = try run(["migrate", "--env", "testing"], environment: database)
            try #require(migration.code == 0, "\(migration.output)")
            return database
        } catch {
            dropDatabase()
            throw error
        }
    }

    func dropDatabase() {
        #expect(throws: Never.self) {
            let raw = try #require(ProcessInfo.processInfo.environment["DATABASE_URL"])
            let server = try #require(URLComponents(string: raw))
            try #require(postgresTool("dropdb", server: server) == 0)
        }
    }

    private func postgresTool(_ name: String, server: URLComponents) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = try [name, "--host", #require(server.host), "--port", String(server.port ?? 5432),
                                 "--username", #require(server.user), "--no-password",
                                 "--maintenance-db", String(server.path.dropFirst()), databaseName]
        process.environment = ProcessInfo.processInfo.environment
            .merging(["PGPASSWORD": server.password ?? ""]) { _, override in override }
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func run(_ arguments: [String], environment: [String: String] = [:], input: Data = Data()) throws -> Result {
        #if os(macOS)
        // Swift Testing can load test images without registering them with Bundle.allBundles.
        var image = Dl_info()
        try #require(dladdr(#dsohandle, &image) != 0)
        let imagePath = try #require(image.dli_fname)
        var products = URL(fileURLWithPath: String(cString: imagePath)).deletingLastPathComponent()
        if let bundle = products.pathComponents.lastIndex(where: { $0.hasSuffix(".xctest") }) {
            let path = NSString.path(withComponents: Array(products.pathComponents[..<bundle]))
            products = URL(fileURLWithPath: path, isDirectory: true)
        }
        #else
        let products = Bundle.main.bundleURL
        #endif
        let stdin = root.appendingPathComponent("stdin")
        try input.write(to: stdin)
        let inputHandle = try FileHandle(forReadingFrom: stdin)
        defer { try? inputHandle.close() }

        let process = Process()
        // CI runs the suite with umask 077, which would hide a wrong mode in the product.
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.currentDirectoryURL = root
        process.arguments = ["-c", #"umask 022; exec "$0" "$@""#, products.appendingPathComponent("swiftregistry").path]
            + arguments
        process.environment = [
            "HOME": root.path,
            "SWIFTREGISTRY_ENV": "testing",
            "ADMIN_ORIGIN": "https://operator.invalid",
            "TOKEN_HASH_PEPPER": "cli-boundary-fixture-pepper",
            "DATABASE_URL": "postgres://fixture:fixture@127.0.0.1:1/fixture?sslmode=disable",
        ].merging(environment) { _, override in override }
        process.standardInput = inputHandle
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(output: String(decoding: bytes, as: UTF8.self), code: process.terminationStatus)
    }
}
