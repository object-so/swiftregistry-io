import ArgumentParser
import Foundation
import Testing
@testable import RegistryCLI

struct AnalyzeCommandTests {
    private func project(resolved: String, registries: String? = nil) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".swiftpm/configuration"), withIntermediateDirectories: true)
        try Data("// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"x\")\n".utf8)
            .write(to: root.appendingPathComponent("Package.swift"))
        try Data(resolved.utf8).write(to: root.appendingPathComponent("Package.resolved"))
        if let registries {
            try Data(registries.utf8).write(to: root.appendingPathComponent(".swiftpm/configuration/registries.json"))
        }
        return root.path
    }

    private struct Report: Decodable {
        struct Finding: Decodable { let location: String; let severity: String; let package: String; let summary: String; let recommendation: String? }
        let passed: Bool
        let pinCount: Int
        let findings: [Finding]
        let notices: [String]
    }

    /// `--json` 은 발견 사항과 안내를 한 문서로 내고, 충돌이 있으면 문서를 낸 뒤 실패로 끝난다.
    @Test
    func jsonReportsFindingsAndFailsOnConflict() throws {
        let conflicting = """
        {"pins":[
         {"identity":"swift-nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio.git","state":{"revision":"abc","version":"2.0.0"}},
         {"identity":"apple.swift-nio","kind":"registry","location":"","state":{"version":"2.0.0"}}
        ],"version":2}
        """
        let registries = #"{"authentication":{},"registries":{"apple":{"url":"https://registry.example.com"}},"version":1}"#
        var out = ""
        let root = try project(resolved: conflicting, registries: registries)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let error = #expect(throws: (any Error).self) {
            try Analyze.parse(["--path", root, "--json"]).execute(output: { out += $0 })
        }
        #expect(error as? ExitCode == .failure)
        let report = try JSONDecoder().decode(Report.self, from: Data(out.utf8))
        #expect(!report.passed)
        #expect(report.pinCount == 2)
        #expect(report.findings.map(\.package) == ["apple.swift-nio"])
        #expect(report.findings.first?.location == "SwiftPM")
        #expect(report.findings.first?.recommendation != nil)
    }

    /// 충돌이 없으면 통과하고, 표준 출력에는 JSON 문서 하나만 있다(사람이 읽는 줄을 섞지 않는다).
    @Test
    func jsonPassesWithoutConflicts() throws {
        var lines: [String] = []
        let root = try project(resolved: #"{"pins":[],"version":2}"#)
        defer { try? FileManager.default.removeItem(atPath: root) }
        try Analyze.parse(["--path", root, "--json"]).execute(output: { lines.append($0) })
        #expect(lines.count == 1)
        let report = try JSONDecoder().decode(Report.self, from: Data(lines[0].utf8))
        #expect(report.passed)
        #expect(report.findings.count == 0)
    }

    /// 읽을 수 없는 Package.resolved 는 JSON 을 내지 않고 실패한다.
    @Test
    func brokenResolvedFailsWithoutJSON() throws {
        var out = ""
        let root = try project(resolved: "not json")
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(throws: (any Error).self) { try Analyze.parse(["--path", root, "--json"]).execute(output: { out += $0 }) }
        #expect(out == "")
    }
}
