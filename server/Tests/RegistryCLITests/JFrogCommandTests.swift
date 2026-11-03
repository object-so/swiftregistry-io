import XCTest
import Foundation
import ArgumentParser
import RegistryCore
@testable import RegistryCLI

final class JFrogCommandTests: XCTestCase {
    func testNoOutboundEnvironmentBlocksBeforeConnectionOrCredentialLookup() async throws {
        let command = try JFrogTestAuth.parse(["--url", "https://acme.jfrog.io", "--token-env", "ABSENT"])
        var calls = 0
        var output: [String] = []
        do {
            try await command.execute(environment: ["REGISTRY_NO_OUTBOUND": "true"], check: { _, _ in
                calls += 1
                return JFrogAuthResult.classify(statusCode: 200, hasToken: false)
            }, output: { output.append($0) })
            XCTFail("no-outbound must fail")
        } catch let code as ExitCode { XCTAssertEqual(code, .failure) }
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(output, ["blocked"])
    }

    let baseURL = "https://acme.jfrog.io/artifactory/api/swift/swift-virtual"
    let secret = "jfrog-secret-never-output"

    func project() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sr-jfrog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("// swift-tools-version:6.0\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
        return root
    }

    func generate(_ root: URL, extra: [String] = []) throws -> String {
        let command = try JFrogGenerateConfig.parse(["--url", baseURL, "--path", root.path] + extra)
        var output = ""
        try command.execute(io: FileManagerFileSafetyIO(), output: { output += $0 + "\n" })
        XCTAssertFalse(output.contains(secret))
        return output
    }

    func testDoctorConnectionOptInAndTokenOutput() async throws {
        let root = try project()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try generate(root)
        for enabled in [false, true] {
            let args = ["--path", root.path, "--token-env", "DOCTOR_TOKEN", "--token-host", "ACME.jfrog.io"]
                + (enabled ? ["--check-connection"] : [])
            let command = try Doctor.parse(args)
            var calls = 0
            var output = ""
            try await command.execute(fileSystem: FileManagerProjectFileSystem(), io: FileManagerFileSafetyIO(),
                environment: enabled ? ["DOCTOR_TOKEN": secret] : [:], check: { url, token in
                    calls += 1
                    XCTAssertEqual(url, self.baseURL)
                    XCTAssertEqual(token, self.secret)
                    return JFrogAuthResult.classify(statusCode: 200, hasToken: token != nil)
                }, output: { output += $0 + "\n" })
            XCTAssertEqual(calls, enabled ? 1 : 0)
            XCTAssertEqual(output.contains("연결·인증 점검: ok"), enabled)
            // 2xx 는 토큰이 통했다는 증거가 아니다 — 정상이 아니라 경고로 보고하고, 종료는 성공(오류 없음)이다.
            XCTAssertEqual(output.contains("[경고] JFrog 연결·인증 점검: ok"), enabled)
            XCTAssertFalse(output.contains(secret))
            XCTAssertTrue(output.contains("JFrog"))
        }
    }

    /// 설정 파일의 URL은 신뢰하지 않는다 — 지정한 호스트가 아니면 토큰 없이 점검하고, 호스트 지정이 없으면 거부한다.
    func testDoctorNeverSendsTokenToUnconfirmedHost() async throws {
        let root = try project()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try generate(root)
        let other = try Doctor.parse(["--path", root.path, "--check-connection", "--token-env", "DOCTOR_TOKEN",
                                      "--token-host", "other.example.com"])
        var sent: [String?] = []
        var output = ""
        try? await other.execute(fileSystem: FileManagerProjectFileSystem(), io: FileManagerFileSafetyIO(),
            environment: ["DOCTOR_TOKEN": secret],
            check: { _, token in sent.append(token); return JFrogAuthResult.classify(statusCode: 401, hasToken: token != nil) },
            output: { output += $0 + "\n" })
        XCTAssertEqual(sent, [nil])
        XCTAssertFalse(output.contains(secret))

        let missing = try Doctor.parse(["--path", root.path, "--check-connection", "--token-env", "DOCTOR_TOKEN"])
        var calls = 0
        do {
            try await missing.execute(fileSystem: FileManagerProjectFileSystem(), io: FileManagerFileSafetyIO(),
                environment: ["DOCTOR_TOKEN": secret],
                check: { _, _ in calls += 1; return JFrogAuthResult(status: .ok, authenticated: nil) }, output: { _ in })
            XCTFail("--token-host 없이 통과하면 안 된다")
        } catch {}
        XCTAssertEqual(calls, 0)
    }

    func testJFrogGenerateSnapshotAndDryRun() throws {
        let root = try project()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent(".swiftpm/configuration")
        _ = try generate(root, extra: ["--dry-run", "--mirror", "https://github.com/acme/pkg=https://mirror.example.com/pkg"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        _ = try generate(root)
        let file = dir.appendingPathComponent("registries.json")
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary,
            ["version": 1, "registries": ["[default]": ["url": baseURL]],
             "authentication": ["acme.jfrog.io": ["type": "token"]]] as NSDictionary)
        XCTAssertFalse(text.contains(secret))
        XCTAssertFalse(text.contains("SWIFTREGISTRY_TOKEN"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("mirrors.json").path))
        let before = try Data(contentsOf: file)
        _ = try generate(root, extra: ["--scope", "newscope", "--dry-run"])
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("bak") }.count, 0)
        _ = try generate(root)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testJFrogMergeBackupAndMirror() throws {
        let root = try project()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent(".swiftpm/configuration")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("registries.json")
        let existing = Data(#"{"version":1,"future":{"keep":true},"registries":{"other":{"url":"https://other.example.com"}}}"#.utf8)
        try existing.write(to: file)
        _ = try generate(root, extra: ["--scope", "acme", "--scope", "second", "--mirror", "https://github.com/acme/pkg=https://mirror.example.com/pkg"])
        let config = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        XCTAssertNotNil(config["future"])
        let registries = config["registries"] as! [String: Any]
        XCTAssertNotNil(registries["other"])
        XCTAssertNotNil(registries["acme"])
        XCTAssertNotNil(registries["second"])
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("bak") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(try XCTUnwrap(backups.first))), existing)
        let mirrors = try MirrorsConfiguration.parse(Data(contentsOf: dir.appendingPathComponent("mirrors.json")))
        XCTAssertEqual(mirrors.mappings.count, 1)
        XCTAssertEqual(mirrors.mappings.first?.mirror, "https://mirror.example.com/pkg")
    }

    func testJFrogAuthBranchesAndSecrets() async throws {
        for (code, expected) in [(200, "ok"), (401, "unauthorized"), (403, "forbidden"), (302, "unexpected"), (-1, "unreachable")] {
            let command = try JFrogTestAuth.parse(["--url", baseURL, "--token-env", "TEST_TOKEN"])
            var lines: [String] = []
            do {
                try await command.execute(environment: ["TEST_TOKEN": secret], check: { url, token in
                    XCTAssertEqual(url, self.baseURL)
                    XCTAssertEqual(token, self.secret)
                    return JFrogAuthResult.classify(statusCode: code == -1 ? nil : code, hasToken: token != nil)
                }, output: { lines.append($0) })
                XCTFail("토큰을 준 점검은 0 으로 끝나지 않는다(유효성을 확인할 수 없다)")
            } catch {
                // 2xx 는 «토큰이 거부되지 않음»일 뿐이다 — 성공(0)도 실패(1)도 아닌 2 로 끝난다.
                XCTAssertEqual((error as? ExitCode)?.rawValue, expected == "ok" ? 2 : 1)
                XCTAssertFalse(String(describing: error).contains(secret))
            }
            XCTAssertEqual(lines.first, expected)
            XCTAssertEqual(lines.count, expected == "ok" ? 2 : 1)
            XCTAssertFalse(lines.joined().contains(secret))
        }
        let noToken = try JFrogTestAuth.parse(["--url", baseURL])
        try await noToken.execute(environment: ["TEST_TOKEN": secret], check: { _, token in
            XCTAssertNil(token); return JFrogAuthResult.classify(statusCode: 204, hasToken: false)
        }, output: { XCTAssertEqual($0, "ok") })
        // 토큰 없는 점검: HTTP 응답을 받았으면(비공개 저장소의 401·403 포함) 도달 가능 — 0 으로 끝난다.
        for (code, expected, succeeds) in [(401, "unauthorized", true), (403, "forbidden", true), (500, "unexpected", true),
                                           (-1, "unreachable", false)] {
            var lines: [String] = []
            do {
                try await noToken.execute(environment: [:], check: { _, _ in
                    JFrogAuthResult.classify(statusCode: code == -1 ? nil : code, hasToken: false)
                }, output: { lines.append($0) })
                XCTAssertTrue(succeeds, expected)
            } catch {
                XCTAssertFalse(succeeds, expected)
                XCTAssertEqual((error as? ExitCode)?.rawValue, 1)
            }
            XCTAssertEqual(lines, [expected])
        }
        // 점검이 토큰의 유효성을 확인해 준 경우에만 토큰을 준 실행이 0 으로 끝난다.
        let verified = try JFrogTestAuth.parse(["--url", baseURL, "--token-env", "TEST_TOKEN"])
        var verifiedLines: [String] = []
        try await verified.execute(environment: ["TEST_TOKEN": secret],
                                   check: { _, _ in JFrogAuthResult(status: .ok, authenticated: true) },
                                   output: { verifiedLines.append($0) })
        XCTAssertEqual(verifiedLines, ["ok"])
        // 점검이 «차단»(사설 주소로 해석되는 이름 등)을 돌려주면 그대로 보고하고 실패로 끝난다.
        let blocked = try JFrogTestAuth.parse(["--url", baseURL, "--token-env", "TEST_TOKEN"])
        var blockedLines: [String] = []
        do {
            try await blocked.execute(environment: ["TEST_TOKEN": secret],
                                      check: { _, _ in JFrogAuthResult(status: .blocked, authenticated: nil) },
                                      output: { blockedLines.append($0) })
            XCTFail("blocked 가 성공으로 끝났다")
        } catch { XCTAssertEqual((error as? ExitCode)?.rawValue, 1) }
        XCTAssertEqual(blockedLines, ["blocked"])
    }

    func testJFrogRejectsURLAndEmptyTokenWithoutRequest() async throws {
        for url in ["http://example.com", "https://\(secret)@example.com", "https://127.0.0.1", "https://10.0.0.1", "https://example.com?token=\(secret)"] {
            let command = try JFrogTestAuth.parse(["--url", url])
            var output = ""
            do {
                try await command.execute(environment: [:], check: { _, _ in XCTFail("request forbidden"); return JFrogAuthResult(status: .ok, authenticated: nil) }, output: { output += $0 })
                XCTFail("invalid URL accepted")
            } catch { XCTAssertEqual((error as? ExitCode)?.rawValue, 1) }
            XCTAssertEqual(output, "blocked")
            let root = try project()
            defer { try? FileManager.default.removeItem(at: root) }
            let generate = try JFrogGenerateConfig.parse(["--url", url, "--path", root.path])
            XCTAssertThrowsError(try generate.execute(io: FileManagerFileSafetyIO(), output: { XCTAssertFalse($0.contains(self.secret)) }))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".swiftpm").path))
        }
        for value in [nil, "", "  ", "secret\r\nheader"] as [String?] {
            let command = try JFrogTestAuth.parse(["--url", baseURL, "--token-env", "TEST_TOKEN"])
            do {
                try await command.execute(environment: value.map { ["TEST_TOKEN": $0] } ?? [:],
                    check: { _, _ in XCTFail("request forbidden"); return JFrogAuthResult(status: .ok, authenticated: nil) },
                    output: { XCTAssertEqual($0, "blocked") })
                XCTFail("empty/unsafe token accepted")
            } catch { XCTAssertFalse(String(describing: error).contains(secret)) }
        }
    }

    func testJFrogCLIOutputAndErrorDoNotExposeToken() throws {
        #if os(macOS)
        let products = try XCTUnwrap(Bundle.allBundles.first { $0.bundlePath.hasSuffix(".xctest") }).bundleURL.deletingLastPathComponent()
        #else
        let products = Bundle.main.bundleURL
        #endif
        for token in [secret, ""] {
            let process = Process()
            process.executableURL = products.appendingPathComponent("swiftregistry")
            process.arguments = ["jfrog", "test-auth", "--url", "https://127.0.0.1", "--token-env", "TEST_TOKEN"]
            process.environment = ProcessInfo.processInfo.environment.merging(["TEST_TOKEN": token]) { _, new in new }
            let stdout = Pipe(), stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            let out = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let err = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertNotEqual(process.terminationStatus, 0)
            XCTAssertFalse(out.contains(secret))
            XCTAssertFalse(err.contains(secret))
            if !token.isEmpty { XCTAssertEqual(out, "blocked\n") }
        }
    }

    func testJFrogSync() throws {
        var lines: [String] = []
        try JFrogSync.parse([]).execute(output: { lines.append($0) })
        XCTAssertEqual(lines, ["stub-complete", "실제 동기화는 후속 페이즈로 이월되었습니다."])
    }

    func testJFrogGenerateWritesXcodeLocationInMixedRoot() throws {
        // 패키지와 Xcode workspace 가 함께 있는 루트: 기본은 패키지 위치, `--xcode` 는 Xcode 가 읽는 위치.
        let root = try project()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("App.xcworkspace"), withIntermediateDirectories: true)
        let packageConfig = root.appendingPathComponent(".swiftpm/configuration/registries.json").path
        let xcodeConfig = root.appendingPathComponent("App.xcworkspace/xcshareddata/swiftpm/configuration/registries.json").path
        _ = try generate(root, extra: ["--xcode"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: xcodeConfig))
        XCTAssertFalse(FileManager.default.fileExists(atPath: packageConfig))
        _ = try generate(root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: packageConfig))
    }
}
