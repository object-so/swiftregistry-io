import Foundation
import XCTest
@testable import RegistryAPI

final class TossPaymentReceiptTests: XCTestCase {
    func testOfficialOpaqueKeyCanBeEncodedWithoutChangingTheBillingEndpoint() throws {
        let key = "Z_sample-Key="
        let path = try HTTPTossClient.billingPath(key)
        XCTAssertEqual(path, "/v1/billing/Z_sample-Key%3D")
        XCTAssertEqual(String(path.dropFirst("/v1/billing/".count)).removingPercentEncoding, key)
        XCTAssertThrowsError(try HTTPTossClient.billingPath(""))
        XCTAssertThrowsError(try HTTPTossClient.billingPath(".."))
        XCTAssertThrowsError(try HTTPTossClient.billingPath("invalid\nkey"))
    }

    func testOfficialMaskedCardNumberDoesNotInventTheHiddenLastDigit() {
        XCTAssertEqual(HTTPTossClient.cardSummary(from: "43301234****123*"), "CARD •••• 123*")
        XCTAssertEqual(HTTPTossClient.cardSummary(from: "****"), "CARD •••• ****")
        XCTAssertEqual(HTTPTossClient.cardSummary(from: nil), "CARD")
        XCTAssertEqual(HTTPTossClient.cardSummary(from: "untrusted"), "CARD")
        XCTAssertEqual(HTTPTossClient.cardSummary(from: "4330123412341234"), "CARD •••• 1234")
    }

    private func receipt(_ changes: [String: Any] = [:]) throws -> Data {
        var fields: [String: Any] = [
            "paymentKey": "synthetic-payment", "orderId": "org-a-order",
            "totalAmount": 9900, "balanceAmount": 9900, "currency": "KRW",
            "status": "DONE", "type": "BILLING", "method": "카드", "mId": "synthetic-merchant",
        ]
        fields.merge(changes) { _, new in new }
        return try JSONSerialization.data(withJSONObject: fields)
    }

    func testConfirmedBillingReceiptAcceptsOfficialResponseMethod() throws {
        XCTAssertEqual(try HTTPTossClient.paymentKey(from: receipt(), orderID: "org-a-order", amount: 9900), "synthetic-payment")
    }

    func testOtherOrganizationOrderOrAmountCannotConfirmPayment() throws {
        for changes: [String: Any] in [["orderId": "org-b-order"], ["totalAmount": 100], ["balanceAmount": 0], ["currency": "USD"]] {
            XCTAssertThrowsError(try HTTPTossClient.paymentKey(from: receipt(changes), orderID: "org-a-order", amount: 9900))
        }
    }

    func testUnsettledCanceledOrNonBillingReceiptCannotConfirmPayment() throws {
        for status in ["READY", "IN_PROGRESS", "WAITING_FOR_DEPOSIT", "CANCELED", "PARTIAL_CANCELED", "ABORTED", "EXPIRED"] {
            XCTAssertThrowsError(try HTTPTossClient.paymentKey(from: receipt(["status": status]), orderID: "org-a-order", amount: 9900))
        }
        for changes: [String: Any] in [["type": "NORMAL"], ["method": "CARD"], ["mId": ""], ["paymentKey": ""]] {
            XCTAssertThrowsError(try HTTPTossClient.paymentKey(from: receipt(changes), orderID: "org-a-order", amount: 9900))
        }
    }

    func testMissingReceiptIdentityAndMalformedDataFailClosed() throws {
        for key in ["orderId", "totalAmount", "balanceAmount", "currency", "status", "type", "method", "mId", "paymentKey"] {
            XCTAssertThrowsError(try HTTPTossClient.paymentKey(from: receipt([key: NSNull()]), orderID: "org-a-order", amount: 9900))
        }
        XCTAssertThrowsError(try HTTPTossClient.paymentKey(from: Data("not-json".utf8), orderID: "org-a-order", amount: 9900))
        XCTAssertThrowsError(try HTTPTossClient.paymentKey(from: receipt(), orderID: "org-a-order", amount: 0))
    }
}


extension TossPaymentReceiptTests {
    func testBillingKeyDeletionRequiresAFinalEmpty200Response() throws {
        XCTAssertNoThrow(try HTTPTossClient.confirmBillingKeyDeletion(statusCode: 200, body: Data()))
        for status in [202, 204, 400, 500] {
            XCTAssertThrowsError(try HTTPTossClient.confirmBillingKeyDeletion(statusCode: status, body: Data()))
        }
        let error = Data("{\"code\":\"INVALID_BILL_KEY_REQUEST\"}".utf8)
        XCTAssertThrowsError(try HTTPTossClient.confirmBillingKeyDeletion(statusCode: 200, body: error))
    }
}
