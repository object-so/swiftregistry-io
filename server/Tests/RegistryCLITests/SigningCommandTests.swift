import ArgumentParser
import Foundation
import RegistryCore
import RegistryTestSupport
import Testing
@testable import RegistryCLI

struct SigningCommandTests {
    @Test
    func evidenceQueriesTheExactReleaseAndDoesNotPrintUpstreamDetails() async throws {
        let command = try SigningEvidence.parse(["ACME.Library", "1.2.3+build", "--json"])
        var printed = ""
        try await command.execute(environment: ["REGISTRY_BASE_URL": "https://registry.example.test/", "SWIFTREGISTRY_TOKEN": "fixture-credential"],
            send: { url, token in
                #expect(url.absoluteString == "https://registry.example.test/acme/library/1.2.3?include=supply-chain")
                #expect(token == "fixture-credential")
                return Data(#"{"id":"acme.library","version":"1.2.3","resources":[{"name":"source-archive","signing":{"signatureFormat":"cms-1.0.0","signatureBase64Encoded":"AAAA"}}],"supplyChain":{"publishAuthorization":"trustedPublisher","provenanceVerified":true,"sbomLinked":false,"policyEvaluation":{"decision":"warn","evaluatedAt":"2026-12-07T00:00:00Z","osvCoverage":"stale","findings":["ignored-finding"]}}}"#.utf8)
            }, output: { printed = $0 })

        let report = try #require(try JSONSerialization.jsonObject(with: Data(printed.utf8)) as? [String: Any])
        #expect(report["id"] as? String == "acme.library")
        #expect(report["version"] as? String == "1.2.3")
        #expect(report["cmsRecorded"] as? Bool == true)
        let evidence = try #require(report["supplyChain"] as? [String: Any])
        #expect(evidence["publishAuthorization"] as? String == "trustedPublisher")
        #expect(evidence["sbomLinked"] as? Bool == false)
        let policy = try #require(evidence["policyEvaluation"] as? [String: Any])
        #expect(policy["decision"] as? String == "warn")
        #expect(policy["osvCoverage"] as? String == "stale")
        #expect(!printed.contains("ignored-finding"))
        #expect(!printed.contains("fixture-credential"))
        #expect(!printed.contains("AAAA"))
    }

    @Test
    func evidenceDistinguishesMissingSummaryAndRejectsUnsafeURLOrWrongRelease() async throws {
        let command = try SigningEvidence.parse(["acme.library", "1.2.3", "--registry-url", "https://registry.example.test", "--json"])
        let older = Data(#"{"id":"acme.library","version":"1.2.3","resources":[]}"#.utf8)
        var printed = ""
        try await command.execute(environment: [:], send: { _, token in
            #expect(token == nil)
            return older
        }, output: { printed = $0 })
        let report = try #require(try JSONSerialization.jsonObject(with: Data(printed.utf8)) as? [String: Any])
        #expect(report["supplyChain"] is NSNull)
        let notice = try #require(report["supplyChainNotice"] as? String)
        #expect(notice.contains("오래된 DB"))
        #expect(notice.contains("발행 당시"))

        do {
            try await command.execute(environment: [:], send: { _, _ in
                Data(#"{"id":"acme.other","version":"1.2.3","resources":[]}"#.utf8)
            }, output: { _ in Issue.record("Another package must never be printed") })
            Issue.record("Another package must be rejected")
        } catch {
            #expect(error is ValidationError)
        }

        let unsafe = try SigningEvidence.parse(["acme.library", "1.2.3", "--registry-url", "http://registry.example.test"])
        do {
            try await unsafe.execute(environment: ["SWIFTREGISTRY_TOKEN": "fixture-credential"],
                send: { _, _ in Issue.record("Credentials must not be sent over HTTP"); return older }, output: { _ in })
            Issue.record("HTTP must be rejected")
        } catch {
            #expect(error is ValidationError)
        }
    }

    @Test
    func doctorDecisionsAndJSON() async throws {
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
                #expect(!fails)
            } catch {
                #expect(fails)
                #expect(error as? ExitCode == .failure)
            }
            let report = try #require(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
            let certificates = try #require(report["certificates"] as? [[String: Any]])
            #expect(certificates.count == 1)
            #expect(certificates[0]["decision"] as? String == decision)
            for key in ["subject", "issuer", "notBefore", "notAfter", "fingerprint"] { #expect(certificates[0][key] != nil) }
            let diagnostic = try #require(certificates[0]["diagnostic"] as? [String: Any])
            #expect(diagnostic["severity"] as? String == (fails ? DiagnosticSeverity.error.rawValue : decision == "valid" ? DiagnosticSeverity.ok.rawValue : DiagnosticSeverity.warning.rawValue))
            #expect(diagnostic["title"] != nil)
            #expect(report["notice"] != nil)
        }
        // 묶음이 아닌 입력: leaf 만 주면 체인이 끊기고, --intermediate 로 중간 인증서를 주면 이어진다.
        let end = "-----END CERTIFICATE-----"
        let parts = try fixture.pemBundle.components(separatedBy: end).filter { $0.contains("BEGIN") }.map { $0 + end }
        #expect(parts.count == 2)
        let leafOnly = directory.appendingPathComponent("leaf-only.pem")
        let intermediate = directory.appendingPathComponent("intermediate.pem")
        try Data(parts[0].utf8).write(to: leafOnly)
        try Data(parts[1].utf8).write(to: intermediate)
        do {
            try await SigningDoctor.parse([leafOnly.path, "--trust-root", root.path]).execute(now: now, output: { _ in })
            Issue.record("chain without intermediate accepted")
        } catch { #expect(error as? ExitCode == .failure) }
        try await SigningDoctor.parse([leafOnly.path, "--intermediate", intermediate.path, "--trust-root", root.path]).execute(now: now, output: { _ in })

        // --trust-root 를 생략하면 `trust install` 이 설치한 디렉터리의 루트를 쓴다.
        let trusted = directory.appendingPathComponent("trusted")
        var notice = ""
        do {
            try await SigningDoctor.parse([leaf.path, "--trust-directory", trusted.path]).execute(now: now, output: { _ in })
            Issue.record("accepted without any trust root")
        } catch { #expect(error as? ExitCode == .failure) }
        try TrustInstall.parse([root.path, "--directory", trusted.path]).execute(output: { _ in })
        try await SigningDoctor.parse([leaf.path, "--trust-directory", trusted.path]).execute(now: now, output: { notice += $0 })
        #expect(notice.contains("플랫폼 기본 신뢰 루트는 포함하지 않습니다"))

        // 인증서가 멀쩡해도 패키지 서명에 못 쓰는 키(P-384)는 거부한다.
        let p384 = directory.appendingPathComponent("p384.pem")
        try Data(PackageSignatureTestCertificates.unsupportedKeyPEM().utf8).write(to: p384)
        var unsupported = ""
        do {
            try await SigningDoctor.parse([p384.path, "--trust-root", root.path]).execute(now: now, output: { unsupported += $0 })
            Issue.record("unsupported key accepted")
        } catch { #expect(error as? ExitCode == .failure) }
        #expect(unsupported.contains("unsupportedKey"))

        let other = try PackageSignatureTestCertificates()
        try Data(other.root.derEncoded).write(to: root)
        var output = ""
        do {
            try await SigningDoctor.parse([leaf.path, "--trust-root", root.path]).execute(now: now, output: { output += $0 })
            Issue.record("mismatched root accepted")
        } catch { #expect(error as? ExitCode == .failure) }
        #expect(output.contains("invalidChain"))
    }

    @Test
    func trustInstallIdempotentAndNonCARejected() throws {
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
        #expect(try Data(contentsOf: installed) == Data(fixture.root.derEncoded))
        let untouched = destination.appendingPathComponent("unrelated")
        try Data("keep".utf8).write(to: untouched)
        let before = try FileManager.default.attributesOfItem(atPath: installed.path)[.modificationDate] as? Date
        try command.execute(output: { _ in })
        #expect(try FileManager.default.attributesOfItem(atPath: installed.path)[.modificationDate] as? Date == before)
        #expect(try Data(contentsOf: untouched) == Data("keep".utf8))
        try Data(fixture.pemBundle.utf8).write(to: source)
        #expect(throws: (any Error).self) { try command.execute(output: { _ in }) }
        try Data("collision".utf8).write(to: installed)
        try Data(fixture.root.derEncoded).write(to: source)
        #expect(throws: (any Error).self) { try command.execute(output: { _ in }) }
        #expect(try Data(contentsOf: installed) == Data("collision".utf8))
    }
}
