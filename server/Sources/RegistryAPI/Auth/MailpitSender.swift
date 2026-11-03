import RegistryCore
import AsyncHTTPClient
import Foundation
import NIOCore
import Vapor

enum MailpitSenderError: Error, Equatable, Sendable { case invalidConfiguration, invalidMessage, unavailable }

/// Development-only transport. Copy and application activation are separate owner-controlled inputs.
struct MailpitSender: Sendable {
    private let endpoint: String
    private let from: String

    init(baseURL: String, from: String, environment: Environment) throws {
        guard environment != .production, Self.validEmail(from) else { throw MailpitSenderError.invalidConfiguration }
        let origin: String
        do { origin = try RegistryBaseURL.validated(baseURL) }
        catch { throw MailpitSenderError.invalidConfiguration }
        guard let host = URL(string: origin)?.host?.lowercased(),
              ["localhost", "127.0.0.1", "[::1]", "::1", "mailpit"].contains(host)
        else { throw MailpitSenderError.invalidConfiguration }
        endpoint = origin + "/api/v1/send"
        self.from = from
    }

    func send(to: String, subject: String, text: String) async throws {
        guard Self.validEmail(to), !subject.isEmpty, subject.utf8.count <= 200,
              !subject.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !text.isEmpty, text.utf8.count <= 16_384, !text.contains("\0")
        else { throw MailpitSenderError.invalidMessage }
        let payload: Data
        do {
            payload = try JSONSerialization.data(withJSONObject: [
                "From": ["Email": from], "To": [["Email": to]], "Subject": subject, "Text": text,
            ])
        } catch { throw MailpitSenderError.invalidMessage }
        var config = HTTPClient.Configuration()
        config.redirectConfiguration = .disallow
        config.timeout = .init(connect: .seconds(5), read: .seconds(5))
        let client = HTTPClient(configuration: config)
        var failed = false
        do {
            var request = HTTPClientRequest(url: endpoint)
            request.method = .POST
            request.headers.add(name: "Content-Type", value: "application/json")
            request.body = .bytes(payload)
            let deadline = NIODeadline.now() + .seconds(10)
            let response = try await client.execute(request, deadline: deadline)
            let body = try await response.body.collect(upTo: 4096)
            struct Receipt: Decodable { let ID: String }
            guard response.status == .ok,
                  let receipt = try? JSONDecoder().decode(Receipt.self, from: Data(body.readableBytesView)), !receipt.ID.isEmpty
            else { throw MailpitSenderError.unavailable }
        } catch { failed = true }
        do { try await client.shutdown() }
        catch { failed = true }
        guard !failed else { throw MailpitSenderError.unavailable }
    }

    private static func validEmail(_ email: String) -> Bool {
        email == EmailNormalization.normalize(email) && EmailNormalization.isValid(email)
            && !email.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
}
