import AsyncHTTPClient
import Crypto
import Foundation
import NIOCore
import Vapor
import RegistryCore

struct TossPayment: Codable, Sendable {
    struct Cancellation: Codable, Sendable {
        let transactionKey: String
        let cancelReason: String
        let cancelAmount: Int
        let cancelStatus: String
    }

    let paymentKey: String
    let orderId: String
    let mId: String
    let currency: String
    let type: String
    let method: String
    let totalAmount: Int
    let balanceAmount: Int
    let status: String
    var cancels: [Cancellation]? = nil
}

struct TossBillingKey: Sendable {
    let billingKey: String
    let cardSummary: String
    let merchantID: String
}

protocol TossClient: Sendable {
    var environment: String { get }
    var credentialID: String { get }
    var cipher: BillingKeyCipher { get }
    func deleteBillingKey(_ billingKey: String) async throws
    func issueBillingKey(authKey: String, customerKey: String, idempotencyKey: String) async throws -> TossBillingKey
    func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> TossPayment
    func payment(orderId: String) async throws -> TossPayment?
    func cancelPayment(paymentKey: String, orderId: String) async throws -> TossPayment
    func cancelOperatorPayment(paymentKey: String, operationID: UUID, amount: Int, expectedBalance: Int) async throws -> TossPayment
}

extension TossClient {
    func cancelOperatorPayment(paymentKey: String, operationID: UUID, amount: Int, expectedBalance: Int) async throws -> TossPayment {
        throw TossError.unavailable
    }
}

enum TossError: Error {
    case unavailable, invalidConfiguration, paymentNotFound, provider(String)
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
    var credentialID: String { SHA256.hash(data: Data(secretKey.utf8)).map { String(format: "%02x", $0) }.joined() }
    init(secretKey: String, cipher: BillingKeyCipher) { self.secretKey = secretKey; self.cipher = cipher }

    private func request(_ path: String, _ payload: [String: String], method: HTTPMethod = .POST, idempotencyKey: String? = nil,
                         timeout: TimeAmount = .seconds(10)) async throws -> Data {
        var config = HTTPClient.Configuration()
        config.redirectConfiguration = .disallow
        config.timeout = .init(connect: .seconds(10), read: timeout)
        let client = HTTPClient(configuration: config)
        do {
            var request = HTTPClientRequest(url: "https://api.tosspayments.com" + path)
            request.method = method
            request.headers.add(name: "Authorization", value: "Basic " + Data((secretKey + ":").utf8).base64EncodedString())
            request.headers.add(name: "Content-Type", value: "application/json")
            if let key = idempotencyKey ?? payload["orderId"] { request.headers.add(name: "Idempotency-Key", value: key) }
            var object: [String: Any] = payload
            for key in ["amount", "cancelAmount", "refundableAmount"] {
                if let amount = payload[key].flatMap(Int.init) { object[key] = amount }
            }
            if method != .GET { request.body = .bytes(try JSONSerialization.data(withJSONObject: object)) }
            let response = try await client.execute(request, deadline: .now() + timeout)
            let body = try await response.body.collect(upTo: 65_536)
            let data = Data(body.readableBytesView)
            guard (200..<300).contains(Int(response.status.code)) else {
                struct ProviderError: Decodable { let code: String }
                let code = (try? JSONDecoder().decode(ProviderError.self, from: data))?.code ?? ""
                if method == .GET, path.hasPrefix("/v1/payments/orders/"), response.status == .notFound,
                   ["NOT_FOUND_PAYMENT", "NOT_FOUND"].contains(code) { throw TossError.paymentNotFound }
                throw TossError.provider(TossError.messageKey(code: code))
            }
            if method == .DELETE { try Self.confirmBillingKeyDeletion(statusCode: Int(response.status.code), body: data) }
            try await client.shutdown()
            return data
        } catch {
            try? await client.shutdown()
            // Never propagate provider bodies, URLs (billing key), or transport errors to logging.
            throw (error as? TossError) ?? TossError.unavailable
        }
    }

    func issueBillingKey(authKey: String, customerKey: String, idempotencyKey: String) async throws -> TossBillingKey {
        struct Card: Decodable { let number: String? }
        struct Receipt: Decodable { let billingKey: String; let customerKey: String; let mId: String; let card: Card? }
        let data = try await request("/v1/billing/authorizations/issue", ["authKey": authKey, "customerKey": customerKey], idempotencyKey: idempotencyKey)
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data), !receipt.billingKey.isEmpty,
              !receipt.mId.isEmpty, receipt.customerKey == customerKey else { throw TossError.unavailable }
        return TossBillingKey(billingKey: receipt.billingKey, cardSummary: Self.cardSummary(from: receipt.card?.number), merchantID: receipt.mId)
    }

    static func cardSummary(from number: String?) -> String {
        let lastFour = number.map { String($0.suffix(4)) } ?? ""
        return lastFour.count == 4 && lastFour.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "*") }) ? "CARD •••• " + lastFour : "CARD"
    }

    static func billingPath(_ billingKey: String) throws -> String {
        "/v1/billing/" + (try encodedIdentifier(billingKey))
    }

    static func encodedIdentifier(_ value: String) throws -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard !value.isEmpty, value != ".", value != "..",
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let encoded = value.addingPercentEncoding(withAllowedCharacters: unreserved) else { throw TossError.unavailable }
        return encoded
    }

    static func confirmBillingKeyDeletion(statusCode: Int, body: Data) throws {
        guard statusCode == 200, body.isEmpty else { throw TossError.unavailable }
    }

    func deleteBillingKey(_ billingKey: String) async throws {
        _ = try await request(Self.billingPath(billingKey), [:], method: .DELETE)
    }

    func charge(billingKey: String, customerKey: String, amount: Int, orderId: String, orderName: String) async throws -> TossPayment {
        // Toss can take 60 seconds to approve an automatic charge, excluding connection setup.
        let data = try await request(Self.billingPath(billingKey),
                                     ["customerKey": customerKey, "amount": String(amount), "orderId": orderId, "orderName": orderName],
                                     timeout: .seconds(70))
        return try Self.confirmedPayment(from: data, orderID: orderId, amount: amount)
    }

    static func paymentKey(from data: Data, orderID: String, amount: Int) throws -> String {
        try confirmedPayment(from: data, orderID: orderID, amount: amount).paymentKey
    }

    static func confirmedPayment(from data: Data, orderID: String, amount: Int) throws -> TossPayment {
        guard amount > 0,
              let receipt = try? JSONDecoder().decode(TossPayment.self, from: data),
              !receipt.paymentKey.isEmpty, !receipt.mId.isEmpty,
              receipt.orderId == orderID, receipt.totalAmount == amount, receipt.balanceAmount == amount,
              receipt.currency == "KRW", receipt.status == "DONE", receipt.type == "BILLING",
              receipt.method == "카드" else { throw TossError.unavailable }
        return receipt
    }

    func payment(orderId: String) async throws -> TossPayment? {
        let encoded = try Self.encodedIdentifier(orderId)
        do { return try JSONDecoder().decode(TossPayment.self, from: await request("/v1/payments/orders/" + encoded, [:], method: .GET)) }
        catch TossError.paymentNotFound { return nil }
        catch { throw (error as? TossError) ?? TossError.unavailable }
    }

    func cancelPayment(paymentKey: String, orderId: String) async throws -> TossPayment {
        let data = try await request("/v1/payments/" + Self.encodedIdentifier(paymentKey) + "/cancel",
            ["cancelReason": "Swift Registry cancellation before settlement"], idempotencyKey: "sr_compensate_" + orderId)
        guard let payment = try? JSONDecoder().decode(TossPayment.self, from: data) else { throw TossError.unavailable }
        return payment
    }

    func cancelOperatorPayment(paymentKey: String, operationID: UUID, amount: Int, expectedBalance: Int) async throws -> TossPayment {
        guard amount > 0, amount <= expectedBalance else { throw TossError.unavailable }
        let reference = "sr_cancel_" + operationID.uuidString.lowercased()
        let data = try await request("/v1/payments/" + Self.encodedIdentifier(paymentKey) + "/cancel", [
            "cancelReason": reference,
            "cancelAmount": String(amount),
            "refundableAmount": String(expectedBalance),
        ], idempotencyKey: reference)
        guard let payment = try? JSONDecoder().decode(TossPayment.self, from: data),
              payment.paymentKey == paymentKey,
              payment.cancels?.contains(where: {
                  $0.cancelReason == reference && $0.cancelAmount == amount && $0.cancelStatus == "DONE" && !$0.transactionKey.isEmpty
              }) == true else { throw TossError.unavailable }
        return payment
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
