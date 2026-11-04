import Crypto
import Foundation
import RegistryCore
import XCTVapor
@testable import RegistryAPI

final class BillingKeyCipherTests: XCTestCase {
    func testEncryptionRoundTripFormatKeyIDAndRandomNonce() throws {
        let data = Data(repeating: 7, count: 32)
        let cipher = try BillingKeyCipher(data: data)
        let first = try cipher.encrypt("synthetic-billing-key")
        let second = try cipher.encrypt("synthetic-billing-key")
        XCTAssertEqual(cipher.keyID, SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined())
        XCTAssertTrue(first.hasPrefix("v1:" + cipher.keyID + ":"))
        XCTAssertEqual(first.split(separator: ":").count, 3)
        let payload = try XCTUnwrap(Data(base64Encoded: String(first.split(separator: ":")[2])))
        XCTAssertEqual(payload.count, 12 + "synthetic-billing-key".utf8.count + 16)
        XCTAssertEqual(try cipher.decrypt(first), "synthetic-billing-key")
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.contains("synthetic-billing-key"))
    }

    func testDecryptionRejectsPlaintextWrongKeyAndTampering() throws {
        let cipher = try BillingKeyCipher(data: Data(repeating: 7, count: 32))
        let encrypted = try cipher.encrypt("synthetic-key")
        let other = try BillingKeyCipher(data: Data(repeating: 8, count: 32))
        XCTAssertThrowsError(try other.decrypt(encrypted))
        XCTAssertThrowsError(try cipher.decrypt("plaintext"))
        XCTAssertThrowsError(try cipher.decrypt("v1:\(cipher.keyID):AAAA"))
        XCTAssertThrowsError(try BillingKeyCipher(data: Data(repeating: 0, count: 31)))
    }

    func testMissingOrInvalidEncryptionKeyFailsBillingStartupValidation() async throws {
        let app = try await Application.make(.testing)
        XCTAssertThrowsError(try configureBilling(app, environment: { $0 == "BILLING_ENABLED" ? "true" : nil }))
        XCTAssertNil(app.tossClient)
        try await app.asyncShutdown()
        XCTAssertThrowsError(try BillingSettings.encryptionCipher(enabled: true, path: nil))
        XCTAssertNil(try BillingSettings.encryptionCipher(enabled: false, path: nil))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(repeating: 1, count: 32).write(to: file)
        XCTAssertThrowsError(try BillingKeyCipher.load(path: file.path))
        try Data(Data(repeating: 1, count: 32).base64EncodedString().utf8).write(to: file)
        XCTAssertNoThrow(try BillingKeyCipher.load(path: file.path))
        XCTAssertThrowsError(try BillingSettings.validate(secret: "unknown", security: "fixture", allowLive: true))
    }

    func testProviderErrorMappingNeverReturnsProviderTextOrUnknownCode() {
        XCTAssertEqual(TossError.messageKey(code: "NOT_FOUND_BILLING_KEY"), "billing.error.authorization")
        XCTAssertEqual(TossError.messageKey(code: "REJECT_CARD_COMPANY"), "billing.error.card")
        XCTAssertEqual(TossError.messageKey(code: "EXCEED_MAX_PAYMENT_AMOUNT"), "billing.error.limit")
        let privateText = "synthetic-provider-message-and-key"
        XCTAssertEqual(TossError.messageKey(code: privateText), "billing.error.unavailable")
        XCTAssertFalse(TossError.provider(TossError.messageKey(code: privateText)).messageKey.contains(privateText))
    }
}
