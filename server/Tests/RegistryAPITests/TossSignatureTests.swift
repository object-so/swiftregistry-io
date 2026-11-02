import Crypto
import Foundation
import RegistryCore
import XCTVapor
@testable import RegistryAPI

final class TossSignatureTests: XCTestCase {
    static func signature(_ body: Data, time: String = "2026-11-03T00:00:00Z", key: String = "synthetic-webhook-secret") -> String {
        var message = body
        message.append(contentsOf: (":" + time).utf8)
        return "v1:" + Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data(key.utf8)))).base64EncodedString()
    }
    func testOriginalBytesSignatureSuccessFailureAndSecondMatch() {
        let body = Data("{\"eventId\":\"fixture\"}".utf8)
        let signature = Self.signature(body)
        let time = "2026-11-03T00:00:00Z"
        XCTAssertTrue(BillingController.validSignature(body: body, time: time, signatures: signature, key: "synthetic-webhook-secret"))
        XCTAssertFalse(BillingController.validSignature(body: body, time: time, signatures: signature, key: "wrong"))
        XCTAssertTrue(BillingController.validSignature(body: body, time: time, signatures: "v1:" + Data(repeating: 0, count: 32).base64EncodedString() + ", " + signature, key: "synthetic-webhook-secret"))
        var modified = body
        modified[0] ^= 1
        XCTAssertFalse(BillingController.validSignature(body: modified, time: time, signatures: signature, key: "synthetic-webhook-secret"))
        XCTAssertFalse(BillingController.validSignature(body: body, time: nil, signatures: signature, key: "synthetic-webhook-secret"))
    }
    func testLiveKeyFailsClosedUnlessExplicitlyAllowed() throws {
        XCTAssertThrowsError(try BillingSettings.validate(secret: "live_sk_synthetic", security: "synthetic", allowLive: false))
        XCTAssertThrowsError(try BillingSettings.validate(secret: "test_sk_synthetic", security: "live_synthetic", allowLive: false))
        XCTAssertNoThrow(try BillingSettings.validate(secret: "test_sk_synthetic", security: "synthetic", allowLive: false))
        XCTAssertNoThrow(try BillingSettings.validate(secret: "live_sk_synthetic", security: "synthetic", allowLive: true))
    }
    func testBillingKeysAreRedactedAsFields() {
        let redactor = LogRedactor()
        XCTAssertTrue(LogRedactor.isSensitiveKey("billing_key"))
        let configured = RegistryLogging.redactor(environment: ["TOSS_SECRET_KEY": "synthetic-secret-fixture", "TOSS_WEBHOOK_SECURITY_KEY": "synthetic-security-fixture"])
        XCTAssertFalse(configured.redact("synthetic-security-fixture").contains("synthetic-security-fixture"))
        XCTAssertFalse(configured.redact("synthetic-secret-fixture").contains("synthetic-secret-fixture"))
        XCTAssertFalse(redactor.redact("billingKey=synthetic-billing-fixture").contains("synthetic-billing-fixture"))
        XCTAssertFalse(redactor.redact("authKey=synthetic-auth-fixture").contains("synthetic-auth-fixture"))
    }
    func testCustomerKeyLengthAndURLSafeAlphabet() {
        let key = BillingController.newCustomerKey()
        XCTAssertTrue((22...50).contains(key.count))
        XCTAssertEqual(key.count, 32)
        XCTAssertTrue(key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
    }
}

final class BillingDisabledRouteTests: XCTestCase {
    func testDisabledBillingRoutesReturn503WithoutReadingKeysOrDatabase() async throws {
        let app = try await Application.make(.testing)
        do {
            try app.register(collection: BillingController())
            let org = UUID().uuidString
            for path in ["api/orgs/\(org)/billing/customer-key", "api/orgs/\(org)/billing/authorize", "api/orgs/\(org)/billing/cancel", "api/billing/toss/webhook"] {
                try await app.test(.POST, path, afterResponse: { res async in XCTAssertEqual(res.status, .serviceUnavailable) })
            }
            try await app.test(.GET, "api/orgs/\(org)/billing", afterResponse: { res async in XCTAssertEqual(res.status, .serviceUnavailable) })
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }
}
