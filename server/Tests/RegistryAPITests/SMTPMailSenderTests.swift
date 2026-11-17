import Foundation
import XCTVapor
@testable import RegistryAPI

final class SMTPMailSenderTests: XCTestCase {
    func testIPHostsOmitSNIWhileDNSHostsKeepTheirVerificationName() {
        for mode in [SMTPSettings.TLS.starttls, .tls] {
            for host in ["127.0.0.1", "127.0.0.2", "::1"] {
                let settings = SMTPSettings(host: host, port: 1025, tls: mode, username: "fixture", password: "fixture")
                XCTAssertNil(settings.tlsServerHostname)
            }
            let dns = SMTPSettings(host: "smtp.example.test", port: 465, tls: mode, username: "fixture", password: "fixture")
            XCTAssertEqual(dns.tlsServerHostname, "smtp.example.test")
        }
    }

    func testDATAEncodingDotStuffsAndUsesCRLFTerminator() {
        XCTAssertEqual(SMTPMailSender.data(".first\n..second\rthird\r\nlast"),
                       "..first\r\n...second\r\nthird\r\nlast\r\n.\r\n")
    }

    func testMessageEncodesUTF8HeadersAndBase64BodyWithCRLF() throws {
        let subject = String(repeating: "한글 제목", count: 8)
        let message = SMTPMailSender.message(from: "sender@example.com", to: "recipient@example.com",
                                             subject: subject, text: "첫 줄\n.second\rthird", date: Date(timeIntervalSince1970: 0), id: "test-id")
        XCTAssertTrue(message.hasPrefix("From: <sender@example.com>\r\nTo: <recipient@example.com>\r\nSubject: =?UTF-8?B?"))
        XCTAssertTrue(message.contains("Date: Thu, 01 Jan 1970 00:00:00 +0000\r\n"))
        XCTAssertTrue(message.contains("Message-ID: <test-id@swiftregistry.io>\r\nMIME-Version: 1.0\r\n"))
        XCTAssertTrue(message.contains("Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n"))
        let parts = message.components(separatedBy: "\r\n\r\n")
        XCTAssertEqual(parts.count, 2)
        let body = try XCTUnwrap(Data(base64Encoded: parts[1], options: .ignoreUnknownCharacters))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "첫 줄\r\n.second\r\nthird")
        XCTAssertFalse(message.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        XCTAssertFalse(message.replacingOccurrences(of: "\r\n", with: "").contains("\r"))
        let words = message.components(separatedBy: "\r\n").filter { $0.hasPrefix("Subject: ") || $0.hasPrefix(" ") }
            .map { $0.replacingOccurrences(of: "Subject: ", with: "").trimmingCharacters(in: .whitespaces) }
        let decoded = try words.map { word -> String in
            XCTAssertLessThanOrEqual(word.utf8.count, 75)
            let payload = String(word.dropFirst(10).dropLast(2))
            return String(decoding: try XCTUnwrap(Data(base64Encoded: payload)), as: UTF8.self)
        }.joined()
        XCTAssertEqual(decoded, subject)
    }

    func testSettingsRejectPlaintextTLSAndMissingHost() {
        for mode in ["none", "plaintext", "false", "", "STARTTLS"] {
            XCTAssertThrowsError(try SMTPSettings.resolved(environment: ["SMTP_HOST": "localhost", "SMTP_TLS": mode])) {
                XCTAssertEqual($0 as? MailConfigurationError, .invalidSetting("SMTP_TLS"))
            }
        }
        XCTAssertThrowsError(try SMTPSettings.resolved(environment: [:])) {
            XCTAssertEqual($0 as? MailConfigurationError, .missingSetting("SMTP_HOST"))
        }
        XCTAssertThrowsError(try SMTPSettings.resolved(environment: ["SMTP_HOST": "localhost", "SMTP_PORT": "0"])) {
            XCTAssertEqual($0 as? MailConfigurationError, .invalidSetting("SMTP_PORT"))
        }
    }

    func testSettingsReadSecretFilesAndDefaultPort() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let username = directory.appendingPathComponent("username")
        let password = directory.appendingPathComponent("password")
        try "smtp-user\r\n".write(to: username, atomically: true, encoding: .utf8)
        try "smtp-password\n".write(to: password, atomically: true, encoding: .utf8)
        var environment = ["SMTP_HOST": "localhost", "SMTP_USERNAME": "ignored", "SMTP_USERNAME_FILE": username.path,
                           "SMTP_PASSWORD_FILE": password.path]
        let settings = try SMTPSettings.resolved(environment: environment)
        XCTAssertEqual(settings.port, 587)
        XCTAssertEqual(settings.tls, .starttls)
        XCTAssertEqual(settings.username, "smtp-user")
        XCTAssertEqual(settings.password, "smtp-password")
        environment["SMTP_TLS"] = "tls"
        XCTAssertEqual(try SMTPSettings.resolved(environment: environment).tls, .tls)
        environment["SMTP_USERNAME_FILE"] = directory.appendingPathComponent("missing").path
        XCTAssertThrowsError(try SMTPSettings.resolved(environment: environment)) // never fall back to inline username
        environment.removeValue(forKey: "SMTP_USERNAME_FILE")
        environment.removeValue(forKey: "SMTP_PASSWORD_FILE")
        environment["SMTP_PASSWORD"] = "inline-is-not-accepted"
        XCTAssertThrowsError(try SMTPSettings.resolved(environment: environment))
    }

    /// Opt in against a disposable local Mailpit with SMTP TLS certificate/key and SMTP auth configured.
    /// On Linux, mount its test CA read-only at the isolated container's system CA bundle path.
    /// NIOSSL's Linux default trust lookup does not read SSL_CERT_FILE. The certificate must match SMTP_HOST.
    /// Mailpit's --smtp-auth-allow-insecure alone is insufficient: this client always requires TLS before AUTH.
    /// Set RUN_SMTP_INTEGRATION_TESTS=1, SMTP_HOST/PORT/TLS/USERNAME/PASSWORD_FILE and SMTP_TEST_FROM/TO.
    /// Run once with starttls and once with tls (Mailpit --smtp-require-tls / --smtp-require-starttls as applicable).
    func testTLSMailpitIntegration() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["RUN_SMTP_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("TLS Mailpit integration requires RUN_SMTP_INTEGRATION_TESTS=1 and a trusted local test CA.")
        }
        let settings = try SMTPSettings.resolved(environment: environment)
        XCTAssertTrue(["localhost", "127.0.0.1", "::1"].contains(settings.host), "Use only a disposable local SMTP server")
        guard ["localhost", "127.0.0.1", "::1"].contains(settings.host) else { return }
        let from = try XCTUnwrap(environment["SMTP_TEST_FROM"])
        let to = try XCTUnwrap(environment["SMTP_TEST_TO"])
        let app = try await Application.make(.testing)
        do {
            try await SMTPMailSender(settings: settings, from: from, group: app.eventLoopGroup)
                .send(to: to, subject: "SMTP 통합 테스트", text: "First\n.dot-stuffing\r\nLast")
            try await app.asyncShutdown()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
    }
}
