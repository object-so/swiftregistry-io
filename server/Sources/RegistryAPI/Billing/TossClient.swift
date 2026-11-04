import AsyncHTTPClient
import Foundation
import NIOCore
import Vapor
import RegistryCore

protocol TossClient: Sendable {
    var environment: String { get }
    var cipher: BillingKeyCipher { get }
    func deleteBillingKey(_ billingKey: String) async throws
    func issueBillingKey(authKey: String, customerKey: String) async throws -> (billingKey: String, cardSummary: String)
    func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> String
}

enum TossError: Error {
    case unavailable, invalidConfiguration, provider(String)
    static func messageKey(code: String) -> String {
        switch code {
        case "NOT_FOUND_BILLING_KEY", "INVALID_BILL_KEY_REQUEST": "billing.error.authorization"
        case "REJECT_CARD_COMPANY", "INVALID_CARD_EXPIRATION", "NOT_SUPPORTED_CARD": "billing.error.card"
        case "EXCEED_MAX_PAYMENT_AMOUNT": "billing.error.limit"
        default: "billing.error.unavailable"
        }
    }
    var messageKey: String {
        if case let .provider(key) = self { return key }
        return "billing.error.unavailable"
    }
}

struct HTTPTossClient: TossClient {
    private let secretKey: String
    let cipher: BillingKeyCipher
    var environment: String { secretKey.hasPrefix("live_sk_") ? "live" : "test" }
    init(secretKey: String, cipher: BillingKeyCipher) { self.secretKey = secretKey; self.cipher = cipher }

    private func post(_ path: String, _ payload: [String: String], delete: Bool = false) async throws -> Data {
        var config = HTTPClient.Configuration()
        config.redirectConfiguration = .disallow
        config.timeout = .init(connect: .seconds(10), read: .seconds(10))
        let client = HTTPClient(configuration: config)
        do {
            var request = HTTPClientRequest(url: "https://api.tosspayments.com" + path)
            request.method = delete ? .DELETE : .POST
            request.headers.add(name: "Authorization", value: "Basic " + Data((secretKey + ":").utf8).base64EncodedString())
            request.headers.add(name: "Content-Type", value: "application/json")
            if let order = payload["orderId"] { request.headers.add(name: "Idempotency-Key", value: order) }
            // amount must be a JSON number for Toss.
            var object: [String: Any] = payload
            if let amount = payload["amount"].flatMap(Int.init) { object["amount"] = amount }
            request.body = .bytes(try JSONSerialization.data(withJSONObject: object))
            let response = try await client.execute(request, deadline: .now() + .seconds(10))
            let body = try await response.body.collect(upTo: 65_536)
            let data = Data(body.readableBytesView)
            guard (200..<300).contains(Int(response.status.code)) else {
                struct ProviderError: Decodable { let code: String }
                let code = (try? JSONDecoder().decode(ProviderError.self, from: data))?.code ?? ""
                throw TossError.provider(TossError.messageKey(code: code))
            }
            try await client.shutdown()
            return data
        } catch {
            try? await client.shutdown()
            // Never propagate provider bodies, URLs (billing key), or transport errors to logging.
            throw (error as? TossError) ?? TossError.unavailable
        }
    }

    func issueBillingKey(authKey: String, customerKey: String) async throws -> (billingKey: String, cardSummary: String) {
        struct Card: Decodable { let number: String? }
        struct Receipt: Decodable { let billingKey: String; let card: Card? }
        let data = try await post("/v1/billing/authorizations/issue", ["authKey": authKey, "customerKey": customerKey])
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data), !receipt.billingKey.isEmpty else { throw TossError.unavailable }
        let lastFour = receipt.card?.number.map { String($0.suffix(4)) } ?? ""
        let summary = lastFour.count == 4 && lastFour.allSatisfy(\.isNumber) ? "CARD •••• " + lastFour : "CARD"
        return (receipt.billingKey, summary)
    }

    func deleteBillingKey(_ billingKey: String) async throws {
        guard !billingKey.isEmpty, billingKey.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { throw TossError.unavailable }
        _ = try await post("/v1/billing/" + billingKey, [:], delete: true)
    }

    func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> String {
        // A billing key is a single opaque path segment, never an arbitrary URL.
        guard !billingKey.isEmpty, billingKey.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { throw TossError.unavailable }
        struct Receipt: Decodable { let paymentKey: String }
        let data = try await post("/v1/billing/" + billingKey, ["customerKey": customerKey, "amount": String(amount), "orderId": orderId, "orderName": orderName])
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data), !receipt.paymentKey.isEmpty else { throw TossError.unavailable }
        return receipt.paymentKey
    }
}

struct BillingSettings {
    static func encryptionCipher(enabled: Bool, path: String?) throws -> BillingKeyCipher? {
        guard enabled else { return nil }
        return try BillingKeyCipher.load(path: path)
    }

    static func validate(secret: String, security: String, allowLive: Bool) throws {
        guard (secret.hasPrefix("test_sk_") || secret.hasPrefix("live_sk_")), !security.isEmpty,
              allowLive || ![secret, security].contains(where: { $0.hasPrefix("live_") || $0.hasPrefix("live_sk_") }) else { throw TossError.invalidConfiguration }
    }
}

private struct TossClientKey: StorageKey { typealias Value = any TossClient }
private struct TossSecurityKey: StorageKey { typealias Value = String }
extension Application {
    var tossClient: (any TossClient)? {
        get { storage[TossClientKey.self] }
        set { storage[TossClientKey.self] = newValue }
    }
    var tossWebhookSecurityKey: String? {
        get { storage[TossSecurityKey.self] }
        set { storage[TossSecurityKey.self] = newValue }
    }
}

func configureBilling(_ app: Application, environment: (String) -> String? = { Environment.get($0) }) throws {
    guard let cipher = try BillingSettings.encryptionCipher(enabled: environment("BILLING_ENABLED") == "true",
        path: environment("BILLING_KEY_ENCRYPTION_KEY_FILE")) else { return }
    guard let secret = try secretEnv("TOSS_SECRET_KEY"), let security = try secretEnv("TOSS_WEBHOOK_SECURITY_KEY") else { throw TossError.invalidConfiguration }
    try BillingSettings.validate(secret: secret, security: security, allowLive: Environment.get("BILLING_ALLOW_LIVE") == "true")
    app.tossClient = HTTPTossClient(secretKey: secret, cipher: cipher)
    app.tossWebhookSecurityKey = security
}
