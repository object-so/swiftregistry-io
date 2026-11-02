import XCTVapor
@testable import RegistryAPI

final class MailpitSenderTests: XCTestCase {
    actor Hits { private(set) var count = 0; func hit() { count += 1 } }

    private func withEndpoint(_ handler: @escaping @Sendable (Request) async throws -> Response,
                              _ body: (String, Hits) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        let hits = Hits()
        do {
            app.post("api", "v1", "send", use: handler)
            for method in [HTTPMethod.GET, .POST] {
                app.on(method, "sink") { _ async -> Response in
                    await hits.hit()
                    return Response(status: .ok, body: .init(string: "{\"ID\":\"unexpected-forward\"}"))
                }
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try XCTUnwrap(app.http.server.shared.localAddress?.port)
            try await body("http://127.0.0.1:\(port)", hits)
            await app.server.shutdown()
            try await app.asyncShutdown()
        } catch {
            await app.server.shutdown()
            try? await app.asyncShutdown()
            throw error
        }
    }

    func testDevelopmentEndpointAndSenderValidationFailClosed() throws {
        for url in ["http://127.0.0.1:8025", "http://mailpit:8025"] {
            XCTAssertThrowsError(try MailpitSender(baseURL: url, from: "registry@example.test", environment: .production))
            _ = try MailpitSender(baseURL: url, from: "registry@example.test", environment: .testing)
        }
        for url in ["http://example.com", "http://mailpit.evil.example", "http://192.0.2.1", "http://user:synthetic-mailpit-secret@mailpit",
                    "http://mailpit?token=synthetic-mailpit-secret", "http://mailpit/api", "http://mailpit#secret", "http://mailpit:99999"] {
            XCTAssertThrowsError(try MailpitSender(baseURL: url, from: "registry@example.test", environment: .testing)) { error in
                XCTAssertFalse(String(describing: error).contains("synthetic-mailpit-secret"))
            }
        }
        for from in ["not-an-email", "sender@example.test\r\nBcc: victim@example.test"] {
            XCTAssertThrowsError(try MailpitSender(baseURL: "http://mailpit:8025", from: from, environment: .testing))
        }
    }

    func testSendEncodesOneRecipientAndTextWithoutExtraHeaders() async throws {
        struct Address: Decodable { let Email: String }
        struct Payload: Decodable { let From: Address; let To: [Address]; let Subject: String; let Text: String }
        try await withEndpoint({ req in
            XCTAssertEqual(req.headers.contentType, .json)
            let payload = try req.content.decode(Payload.self)
            XCTAssertEqual(payload.From.Email, "registry@example.test")
            XCTAssertEqual(payload.To.map(\.Email), ["recipient@example.test"])
            XCTAssertEqual(payload.Subject, "Synthetic fixture")
            XCTAssertTrue(payload.Text == "synthetic-mailpit-body-secret")
            let json = try JSONSerialization.jsonObject(with: Data(req.body.data!.readableBytesView)) as! [String: Any]
            XCTAssertEqual(Set(json.keys), ["From", "To", "Subject", "Text"])
            return Response(status: .ok, body: .init(string: "{\"ID\":\"fixture-id\"}"))
        }, { baseURL, _ in
            let sender = try MailpitSender(baseURL: baseURL, from: "registry@example.test", environment: .testing)
            try await sender.send(to: "recipient@example.test", subject: "Synthetic fixture", text: "synthetic-mailpit-body-secret")
        })
    }

    func testRedirectsAreRejectedWithoutForwardingMail() async throws {
        for code in [301, 302, 303, 307, 308] {
            try await withEndpoint({ _ in
                Response(status: .init(statusCode: code), headers: ["Location": "/sink"])
            }, { baseURL, hits in
                let sender = try MailpitSender(baseURL: baseURL, from: "registry@example.test", environment: .testing)
                do {
                    try await sender.send(to: "recipient@example.test", subject: "Synthetic fixture", text: "synthetic-mailpit-body-secret")
                    XCTFail("Redirect must not be followed")
                } catch { XCTAssertEqual(error as? MailpitSenderError, .unavailable) }
                let count = await hits.count
                XCTAssertEqual(count, 0)
            })
        }
    }

    func testBadResponsesAndInputErrorsDoNotEchoSensitiveData() async throws {
        for (status, body) in [(HTTPResponseStatus.badRequest, "synthetic-mailpit-response-secret"),
                               (.ok, "not-json synthetic-mailpit-response-secret"), (.ok, "{\"ID\":\"\"}"),
                               (.ok, String(repeating: "x", count: 4097))] {
            try await withEndpoint({ _ in Response(status: status, body: .init(string: body)) }, { baseURL, _ in
                let sender = try MailpitSender(baseURL: baseURL, from: "registry@example.test", environment: .testing)
                do {
                    try await sender.send(to: "recipient@example.test", subject: "Synthetic fixture", text: "synthetic-mailpit-body-secret")
                    XCTFail("Invalid response must fail")
                } catch {
                    XCTAssertEqual(error as? MailpitSenderError, .unavailable)
                    XCTAssertFalse(String(describing: error).contains("synthetic-mailpit-response-secret"))
                }
            })
        }
        let sender = try MailpitSender(baseURL: "http://127.0.0.1:1", from: "registry@example.test", environment: .testing)
        for (to, subject, text) in [("bad", "fixture", "fixture"), ("recipient@example.test", "x\r\nBcc:y", "fixture"),
                                    ("recipient@example.test", "fixture", String(repeating: "x", count: 16_385))] {
            do {
                try await sender.send(to: to, subject: subject, text: text)
                XCTFail("Invalid input must fail before networking")
            } catch { XCTAssertEqual(error as? MailpitSenderError, .invalidMessage) }
        }
    }
}
