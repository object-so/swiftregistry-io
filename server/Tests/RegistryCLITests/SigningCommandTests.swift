import ArgumentParser
import Foundation
import RegistryCore
import RegistryTestSupport
import XCTest
@testable import RegistryCLI

final class SigningCommandTests: XCTestCase {
    func testDoctorDecisionsAndJSON() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = PackageSignatureTestCertificates.time
        let fixture = try PackageSignatureTestCertificates(intermediate: true, lifetime: 90 * 86400)
        let leaf = directory.appendingPathComponent("leaf.pem")
        let root = directory.appendingPathComponent("root.der")
        try Data(fixture.pemBundle.utf8).write(to: leaf)
        try Data(fixture.root.derEncoded).write(to: root)
        for (time, decision, fails) in [(now, "valid", false), (now.addingTimeInterval(70 * 86400), "expiringSoon", false),
                                        (now.addingTimeInterval(91 * 86400), "expired", true)] {
            let command = try SigningDoctor.parse([leaf.path, "--trust-root", root.path, "--json"])
            var output = ""
            do {
                try await command.execute(now: time, output: { output += $0 })
                XCTAssertFalse(fails)
            } catch {
                XCTAssertTrue(fails)
                XCTAssertEqual(error as? ExitCode, .failure)
            }
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
            let certificates = try XCTUnwrap(report["certificates"] as? [[String: Any]])
            XCTAssertEqual(certificates.count, 1)
            XCTAssertEqual(certificates[0]["decision"] as? String, decision)
            for key in ["subject", "issuer", "notBefore", "notAfter", "fingerprint"] { XCTAssertNotNil(certificates[0][key]) }
            let diagnostic = try XCTUnwrap(certificates[0]["diagnostic"] as? [String: Any])
            XCTAssertEqual(diagnostic["severity"] as? String, fails ? DiagnosticSeverity.error.rawValue : decision == "valid" ? DiagnosticSeverity.ok.rawValue : DiagnosticSeverity.warning.rawValue)
            XCTAssertNotNil(diagnostic["title"])
            XCTAssertNotNil(report["notice"])
        }
        let other = try PackageSignatureTestCertificates()
        try Data(other.root.derEncoded).write(to: root)
        var output = ""
        do {
            try await SigningDoctor.parse([leaf.path, "--trust-root", root.path]).execute(now: now, output: { output += $0 })
            XCTFail("mismatched root accepted")
        } catch { XCTAssertEqual(error as? ExitCode, .failure) }
        XCTAssertTrue(output.contains("invalidChain"))
    }

    func testTrustInstallIdempotentAndNonCARejected() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try PackageSignatureTestCertificates()
        let source = directory.appendingPathComponent("root.pem")
        let destination = directory.appendingPathComponent("trusted")
        try Data(fixture.root.pemEncoded.utf8).write(to: source)
        let command = try TrustInstall.parse([source.path, "--directory", destination.path])
        try command.execute(output: { _ in })
        let installed = destination.appendingPathComponent(fixture.root.fingerprint + ".der")
        XCTAssertEqual(try Data(contentsOf: installed), Data(fixture.root.derEncoded))
        let untouched = destination.appendingPathComponent("unrelated")
        try Data("keep".utf8).write(to: untouched)
        let before = try FileManager.default.attributesOfItem(atPath: installed.path)[.modificationDate] as? Date
        try command.execute(output: { _ in })
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: installed.path)[.modificationDate] as? Date, before)
        XCTAssertEqual(try Data(contentsOf: untouched), Data("keep".utf8))
        try Data(fixture.pemBundle.utf8).write(to: source)
        XCTAssertThrowsError(try command.execute(output: { _ in }))
        try Data("collision".utf8).write(to: installed)
        try Data(fixture.root.derEncoded).write(to: source)
        XCTAssertThrowsError(try command.execute(output: { _ in }))
        XCTAssertEqual(try Data(contentsOf: installed), Data("collision".utf8))
    }
}
