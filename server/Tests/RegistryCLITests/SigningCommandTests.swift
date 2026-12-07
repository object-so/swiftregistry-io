import ArgumentParser
import Foundation
import RegistryCore
import RegistryTestSupport
import XCTest
@testable import RegistryCLI

final class SigningCommandTests: XCTestCase {
    func testEvidenceQueriesTheExactReleaseAndDoesNotPrintUpstreamDetails() async throws {
        let command = try SigningEvidence.parse(["ACME.Library", "1.2.3+build", "--json"])
        var printed = ""
        try await command.execute(environment: ["REGISTRY_BASE_URL": "https://registry.example.test/", "SWIFTREGISTRY_TOKEN": "fixture-credential"],
            send: { url, token in
                XCTAssertEqual(url.absoluteString, "https://registry.example.test/acme/library/1.2.3?include=supply-chain")
                XCTAssertEqual(token, "fixture-credential")
                return Data(#"{"id":"acme.library","version":"1.2.3","resources":[{"name":"source-archive","signing":{"signatureFormat":"cms-1.0.0","signatureBase64Encoded":"AAAA"}}],"supplyChain":{"publishAuthorization":"trustedPublisher","provenanceVerified":true,"sbomLinked":false,"policyEvaluation":{"decision":"warn","evaluatedAt":"2026-12-07T00:00:00Z","osvCoverage":"stale","findings":["ignored-finding"]}}}"#.utf8)
            }, output: { printed = $0 })

        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(printed.utf8)) as? [String: Any])
        XCTAssertEqual(report["id"] as? String, "acme.library")
        XCTAssertEqual(report["version"] as? String, "1.2.3")
        XCTAssertEqual(report["cmsRecorded"] as? Bool, true)
        let evidence = try XCTUnwrap(report["supplyChain"] as? [String: Any])
        XCTAssertEqual(evidence["publishAuthorization"] as? String, "trustedPublisher")
        XCTAssertEqual(evidence["sbomLinked"] as? Bool, false)
        let policy = try XCTUnwrap(evidence["policyEvaluation"] as? [String: Any])
        XCTAssertEqual(policy["decision"] as? String, "warn")
        XCTAssertEqual(policy["osvCoverage"] as? String, "stale")
        XCTAssertFalse(printed.contains("ignored-finding"))
        XCTAssertFalse(printed.contains("fixture-credential"))
        XCTAssertFalse(printed.contains("AAAA"))
    }

    func testEvidenceDistinguishesMissingSummaryAndRejectsUnsafeURLOrWrongRelease() async throws {
        let command = try SigningEvidence.parse(["acme.library", "1.2.3", "--registry-url", "https://registry.example.test", "--json"])
        let older = Data(#"{"id":"acme.library","version":"1.2.3","resources":[]}"#.utf8)
        var printed = ""
        try await command.execute(environment: [:], send: { _, token in
            XCTAssertNil(token)
            return older
        }, output: { printed = $0 })
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(printed.utf8)) as? [String: Any])
        XCTAssertTrue(report["supplyChain"] is NSNull)
        let notice = try XCTUnwrap(report["supplyChainNotice"] as? String)
        XCTAssertTrue(notice.contains("오래된 DB"))
        XCTAssertTrue(notice.contains("발행 당시"))

        do {
            try await command.execute(environment: [:], send: { _, _ in
                Data(#"{"id":"acme.other","version":"1.2.3","resources":[]}"#.utf8)
            }, output: { _ in XCTFail("Another package must never be printed") })
            XCTFail("Another package must be rejected")
        } catch {
            XCTAssertTrue(error is ValidationError)
        }

        let unsafe = try SigningEvidence.parse(["acme.library", "1.2.3", "--registry-url", "http://registry.example.test"])
        do {
            try await unsafe.execute(environment: ["SWIFTREGISTRY_TOKEN": "fixture-credential"],
                send: { _, _ in XCTFail("Credentials must not be sent over HTTP"); return older }, output: { _ in })
            XCTFail("HTTP must be rejected")
        } catch {
            XCTAssertTrue(error is ValidationError)
        }
    }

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
        // 묶음이 아닌 입력: leaf 만 주면 체인이 끊기고, --intermediate 로 중간 인증서를 주면 이어진다.
        let end = "-----END CERTIFICATE-----"
        let parts = try fixture.pemBundle.components(separatedBy: end).filter { $0.contains("BEGIN") }.map { $0 + end }
        XCTAssertEqual(parts.count, 2)
        let leafOnly = directory.appendingPathComponent("leaf-only.pem")
        let intermediate = directory.appendingPathComponent("intermediate.pem")
        try Data(parts[0].utf8).write(to: leafOnly)
        try Data(parts[1].utf8).write(to: intermediate)
        do {
            try await SigningDoctor.parse([leafOnly.path, "--trust-root", root.path]).execute(now: now, output: { _ in })
            XCTFail("chain without intermediate accepted")
        } catch { XCTAssertEqual(error as? ExitCode, .failure) }
        try await SigningDoctor.parse([leafOnly.path, "--intermediate", intermediate.path, "--trust-root", root.path]).execute(now: now, output: { _ in })

        // --trust-root 를 생략하면 `trust install` 이 설치한 디렉터리의 루트를 쓴다.
        let trusted = directory.appendingPathComponent("trusted")
        var notice = ""
        do {
            try await SigningDoctor.parse([leaf.path, "--trust-directory", trusted.path]).execute(now: now, output: { _ in })
            XCTFail("accepted without any trust root")
        } catch { XCTAssertEqual(error as? ExitCode, .failure) }
        try TrustInstall.parse([root.path, "--directory", trusted.path]).execute(output: { _ in })
        try await SigningDoctor.parse([leaf.path, "--trust-directory", trusted.path]).execute(now: now, output: { notice += $0 })
        XCTAssertTrue(notice.contains("플랫폼 기본 신뢰 루트는 포함하지 않습니다"))

        // 인증서가 멀쩡해도 패키지 서명에 못 쓰는 키(P-384)는 거부한다.
        let p384 = directory.appendingPathComponent("p384.pem")
        try Data(PackageSignatureTestCertificates.unsupportedKeyPEM().utf8).write(to: p384)
        var unsupported = ""
        do {
            try await SigningDoctor.parse([p384.path, "--trust-root", root.path]).execute(now: now, output: { unsupported += $0 })
            XCTFail("unsupported key accepted")
        } catch { XCTAssertEqual(error as? ExitCode, .failure) }
        XCTAssertTrue(unsupported.contains("unsupportedKey"))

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
