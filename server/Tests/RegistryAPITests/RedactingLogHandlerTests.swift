import Foundation
import Testing
import Vapor
import VaporTesting
import RegistryCore
@testable import RegistryAPI

private final class LogCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [LogEvent] = []
    func append(_ event: LogEvent) { lock.lock(); defer { lock.unlock() }; entries.append(event) }
    var events: [LogEvent] { lock.lock(); defer { lock.unlock() }; return entries }
}

private struct CaptureLogHandler: LogHandler {
    let capture: LogCapture
    var metadata: Logger.Metadata = [:]
    var logLevel: Logger.Level = .trace
    var metadataProvider: Logger.MetadataProvider?
    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }
    func log(event: LogEvent) {
        var event = event
        event.metadata = metadata.merging(event.metadata ?? [:]) { _, value in value }
        capture.append(event)
    }
}

private struct FixtureLogError: Error, CustomStringConvertible {
    var description: String { "Authorization: Bearer error-fixture" }
}

struct RedactingLogHandlerTests {
    @Test(arguments: ["swr_fixture_metadata_key", "opaque-metadata-key"])
    func subscriptMetadataKeysAreRedacted(_ key: String) throws {
        let capture = LogCapture()
        var logger = Logger(label: "fixture") { _ in
            RedactingLogHandler(output: CaptureLogHandler(capture: capture), redactor: .init(secrets: ["opaque-metadata-key"]))
        }
        logger[metadataKey: key] = "first"
        #expect(logger[metadataKey: key]?.description == "first")
        logger.info("safe")
        let event = try #require(capture.events.first)
        #expect(!String(describing: event.metadata).contains(key))
        #expect(event.metadata?[LogRedactor.replacement]?.description == "first")
        logger[metadataKey: key] = nil
        #expect(logger[metadataKey: key] == nil)
        logger.info("after removal")
        #expect(capture.events[1].metadata?.isEmpty == true)
    }

    @Test func secretFileErrorDoesNotDescribePathsOrUnderlyingValues() {
        let error = SecretFileError(variable: "TOKEN_HASH_PEPPER", path: "/fixture-private-path", reason: "fixture-error-token")
        for text in [String(describing: error), String(reflecting: error)] {
            #expect(!text.contains("fixture-private-path"))
            #expect(!text.contains("fixture-error-token"))
            #expect(text.contains("TOKEN_HASH_PEPPER_FILE"))
        }
    }

    @Test func discoversFileBackedDatabaseURL() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let value = "postgres://fixture:fixture-password@private-db.example/catalog"
        try value.write(to: file, atomically: true, encoding: .utf8)
        let redactor = RegistryLogging.redactor(environment: ["DATABASE_URL_FILE": file.path])
        #expect(redactor.redact(value) == "[REDACTED]")
    }

    @Test func unrelatedSecretFilesDoNotFailDiscovery() {
        let redactor = RegistryLogging.redactor(environment: ["NPM_TOKEN_FILE": "/missing-fixture-npm-file", "NPM_TOKEN": "opaque-npm-token"])
        #expect(redactor.redact("safe") == "safe")
        #expect(redactor.redact("opaque-npm-token") == "[REDACTED]")
    }

    @Test func discoversAPIKeyValues() {
        let redactor = RegistryLogging.redactor(environment: ["API_KEY": "opaque-api-value"])
        #expect(redactor.redact("opaque-api-value") == "[REDACTED]")
    }

    @Test func bootstrapHandlerRedactsItsLabel() {
        let handler = RegistryLogging.handler(label: "swr_fixture_label_token", level: .info, redactor: .init())
        #expect(!String(reflecting: handler).contains("swr_fixture_label_token"))
        handler.log(event: .init(level: .info, message: "safe label smoke", metadata: nil, source: "test", file: #file, function: #function, line: #line))
    }

    @Test func requestLogsAreRedactedWithoutChangingResponse() async throws {
        let capture = LogCapture()
        let app = try await Application.make(.testing)
        app.logger = Logger(label: "request-fixture") { _ in RedactingLogHandler(output: CaptureLogHandler(capture: capture)) }
        app.get("probe") { request -> Response in
            request.logger.info("\(request.url)", metadata: ["headers": .dictionary([
                "Authorization": .string(request.headers.first(name: .authorization) ?? ""),
                "Cookie": .string(request.headers.first(name: .cookie) ?? ""),
                "set-cookie": "opaque-response-cookie",
            ])])
            let response = Response(status: .ok, body: .init(string: "opaque-response-body"))
            response.headers.add(name: .setCookie, value: "swr_session=opaque-response-cookie")
            return response
        }
        do {
            try await app.testing().test(.GET, "/probe?X-Amz-Signature=opaque-signature", headers: [
                "Authorization": "Bearer opaque-auth", "Cookie": "swr_session=opaque-cookie",
            ], afterResponse: { response async in
                #expect(response.status == .ok)
                #expect(response.body.string == "opaque-response-body")
                #expect(response.headers.first(name: .setCookie) == "swr_session=opaque-response-cookie")
            })
            let logs = capture.events.map { $0.message.description + String(describing: $0.metadata) }.joined(separator: "\n")
            #expect(!logs.contains("opaque"))
            #expect(logs.contains("[REDACTED]"))
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test func sensitiveDTODescriptionsKeepWireValues() throws {
        let login = LoginRequest(email: "user@example.com", password: "opaque-password")
        let signup = SignupRequest(email: "user@example.com", password: "opaque-password", name: nil)
        let probe = JFrogProbeRequest(token: "opaque-token")
        let tokenResponse = CreatedTokenResponse(id: UUID(), token: "opaque-token", name: "fixture", scopes: [], expiresAt: nil, createdAt: nil)
        let storedUser = StoredUser(id: UUID(), email: "user@example.com", name: "User", passwordHash: "opaque-password-hash")
        let sessionRecord = NewSessionRecord(userID: UUID(), tokenHash: "opaque-token-hash", expiresAt: Date())
        let tokenRecord = NewTokenRecord(organizationID: UUID(), name: "fixture", tokenHash: "opaque-token-hash", scopes: [], expiresAt: nil)
        let token = Token()
        token.tokenHash = "opaque-token-hash"
        let session = Session()
        session.tokenHash = "opaque-token-hash"
        for value in [login, signup, probe, tokenResponse, storedUser, sessionRecord, tokenRecord, token, session] as [Any] {
            #expect(!String(describing: value).contains("opaque"))
            #expect(!String(reflecting: value).contains("opaque"))
        }
        #expect(String(decoding: try JSONEncoder().encode(login), as: UTF8.self).contains("opaque-password"))
        #expect(String(decoding: try JSONEncoder().encode(tokenResponse), as: UTF8.self).contains("opaque-token"))
        let user = User(email: "user@example.com", name: "User", passwordHash: "opaque-password-hash")
        #expect(!String(describing: user).contains("opaque"))
        #expect(!String(reflecting: user).contains("opaque"))
    }

    @Test func sanitizesEveryOutputFieldAndPreservesValueSemantics() {
        let capture = LogCapture()
        var logger = Logger(label: "fixture") { _ in
            RedactingLogHandler(output: CaptureLogHandler(capture: capture, metadataProvider: .init { ["pepper": "opaque-pepper"] }))
        }
        logger[metadataKey: "headers"] = .dictionary(["Authorization": "opaque-auth", "Cookie": "opaque-cookie", "Set-Cookie": "opaque-response", "api-key": "opaque-api-key"])
        logger[metadataKey: "items"] = .array(["swr_fixture_token", .dictionary(["privateKey": "opaque-key"])])
        var copied = logger
        copied.logLevel = .error
        copied[metadataKey: "safe"] = "copy"
        #expect(logger.logLevel == .trace)
        #expect(logger[metadataKey: "safe"] == nil)
        logger.error("GET /probe?X-Amz-Signature=opaque-signature", error: FixtureLogError(), metadata: ["password": "opaque-password"])
        let event = capture.events[0]
        let text = event.message.description + String(describing: event.metadata) + String(reflecting: event.error)
        for value in ["opaque", "error-fixture", "swr_fixture_token"] { #expect(!text.contains(value)) }
        #expect(text.contains("[REDACTED]"))
    }
}
