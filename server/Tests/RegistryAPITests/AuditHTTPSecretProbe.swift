import Fluent
import Foundation
import SQLKit
import XCTVapor
@testable import RegistryAPI
@testable import RegistryCore

/// Observes actual HTTP boundaries; synthetic credential values never leave the fixture.
final class AuditHTTPSecretProbe: AsyncMiddleware, @unchecked Sendable {
    static let query = "?X-Amz-Signature=opaque-signature-canary"
    static let markedEmail = "owner@example.invalid password=opaque-audit-canary"
    private let capture = LogCapture()
    private let lock = NSLock()
    private var responses: [String] = []
    private var credentials = Set<String>()

    func install(_ app: Application) {
        let capture = capture
        app.logger = Logger(label: "audit-http-fixture") { _ in RedactingLogHandler(output: CaptureLogHandler(capture: capture)) }
        app.middleware.use(self, at: .beginning)
        configureAuditLog(app)
    }

    static func session(_ request: inout XCTHTTPRequest) {
        SigningRouteTests.session(&request)
        request.headers.replaceOrAdd(name: .authorization, value: "Bearer opaque-auth-canary")
    }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        captureCredentials(request)
        request.logger.info("security-probe-request \(request.url)", metadata: ["headers": .dictionary([
            "Authorization": .string(request.headers.first(name: .authorization) ?? ""),
            "Cookie": .string(request.headers.first(name: .cookie) ?? ""),
        ])])
        return try await next.respond(to: request)
    }

    func record(_ status: HTTPResponseStatus, headers: HTTPHeaders, body: String) {
        let full = "\(status)\n" + headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n") + "\n" + body
        lock.lock(); defer { lock.unlock() }; responses.append(full)
    }

    func verify(on database: any Database, requestCount: Int, auditCount: Int) async throws -> String {
        let sql = try XCTUnwrap(database as? any SQLDatabase)
        let rows = try await sql.raw("SELECT row_to_json(audit_events)::text AS payload FROM audit_events").all()
        let audits = try rows.map { try $0.decode(column: "payload", as: String.self) }.joined(separator: "\n")
        let events = capture.events
        let logs = events.map { $0.message.description + String(describing: $0.metadata) + String(reflecting: $0.error) }.joined(separator: "\n")
        let recorded = responseSnapshot()
        XCTAssertEqual(recorded.count, requestCount)
        XCTAssertEqual(events.filter { $0.message.description.hasPrefix("security-probe-request ") }.count, requestCount)
        XCTAssertEqual(rows.count, auditCount)
        XCTAssertTrue(logs.contains(LogRedactor.replacement))
        XCTAssertTrue(audits.contains(LogRedactor.replacement))
        let observed = credentialSnapshot()
        XCTAssertTrue(observed.contains("swr_valid"))
        XCTAssertGreaterThanOrEqual(observed.count, 2)
        for secret in ["swr_valid", "opaque-auth-canary", "opaque-signature-canary", "opaque-audit-canary", "opaque-private-canary"] + Array(observed) {
            XCTAssertFalse(logs.contains(secret))
            XCTAssertFalse(recorded.joined().contains(secret))
            XCTAssertFalse(audits.contains(secret))
        }
        return audits
    }

    private func captureCredentials(_ request: Request) {
        let values = [request.cookies[SessionCookie.name]?.string,
                      request.cookies[DashboardCSRF.cookieName(production: request.application.environment == .production)]?.string,
                      request.headers.first(name: DashboardCSRF.header)]
        lock.lock(); defer { lock.unlock() }
        for value in values.compactMap({ $0 }) where !value.isEmpty { credentials.insert(value) }
    }

    private func credentialSnapshot() -> Set<String> {
        lock.lock(); defer { lock.unlock() }; return credentials
    }

    private func responseSnapshot() -> [String] {
        lock.lock(); defer { lock.unlock() }; return responses
    }
}
