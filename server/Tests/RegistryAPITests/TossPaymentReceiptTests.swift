import Foundation
import Testing
@testable import RegistryAPI

struct TossPaymentReceiptTests {
    @Test func officialOpaqueKeyCanBeEncodedWithoutChangingTheBillingEndpoint() throws {
        let key = "Z_sample-Key="
        let path = try HTTPTossClient.billingPath(key)
        #expect(path == "/v1/billing/Z_sample-Key%3D")
        #expect(String(path.dropFirst("/v1/billing/".count)).removingPercentEncoding == key)
        #expect(throws: (any Error).self) { try HTTPTossClient.billingPath("") }
        #expect(throws: (any Error).self) { try HTTPTossClient.billingPath("..") }
        #expect(throws: (any Error).self) { try HTTPTossClient.billingPath("invalid\nkey") }
    }

    @Test func officialMaskedCardNumberDoesNotInventTheHiddenLastDigit() {
        #expect(HTTPTossClient.cardSummary(from: "43301234****123*") == "CARD •••• 123*")
        #expect(HTTPTossClient.cardSummary(from: "****") == "CARD •••• ****")
        #expect(HTTPTossClient.cardSummary(from: nil) == "CARD")
        #expect(HTTPTossClient.cardSummary(from: "untrusted") == "CARD")
        #expect(HTTPTossClient.cardSummary(from: "4330123412341234") == "CARD •••• 1234")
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

    @Test func confirmedBillingReceiptAcceptsOfficialResponseMethod() throws {
        #expect(try HTTPTossClient.paymentKey(from: receipt(), orderID: "org-a-order", amount: 9900) == "synthetic-payment")
    }

    @Test func otherOrganizationOrderOrAmountCannotConfirmPayment() throws {
        for changes: [String: Any] in [["orderId": "org-b-order"], ["totalAmount": 100], ["balanceAmount": 0], ["currency": "USD"]] {
            #expect(throws: (any Error).self) { try HTTPTossClient.paymentKey(from: receipt(changes), orderID: "org-a-order", amount: 9900) }
        }
    }

    @Test func unsettledCanceledOrNonBillingReceiptCannotConfirmPayment() throws {
        for status in ["READY", "IN_PROGRESS", "WAITING_FOR_DEPOSIT", "CANCELED", "PARTIAL_CANCELED", "ABORTED", "EXPIRED"] {
            #expect(throws: (any Error).self) { try HTTPTossClient.paymentKey(from: receipt(["status": status]), orderID: "org-a-order", amount: 9900) }
        }
        for changes: [String: Any] in [["type": "NORMAL"], ["method": "CARD"], ["mId": ""], ["paymentKey": ""]] {
            #expect(throws: (any Error).self) { try HTTPTossClient.paymentKey(from: receipt(changes), orderID: "org-a-order", amount: 9900) }
        }
    }

    @Test func missingReceiptIdentityAndMalformedDataFailClosed() throws {
        for key in ["orderId", "totalAmount", "balanceAmount", "currency", "status", "type", "method", "mId", "paymentKey"] {
            #expect(throws: (any Error).self) { try HTTPTossClient.paymentKey(from: receipt([key: NSNull()]), orderID: "org-a-order", amount: 9900) }
        }
        #expect(throws: (any Error).self) { try HTTPTossClient.paymentKey(from: Data("not-json".utf8), orderID: "org-a-order", amount: 9900) }
        #expect(throws: (any Error).self) { try HTTPTossClient.paymentKey(from: receipt(), orderID: "org-a-order", amount: 0) }
    }
}


extension TossPaymentReceiptTests {
    @Test func billingKeyDeletionRequiresAFinalEmpty200Response() throws {
        #expect(throws: Never.self) { try HTTPTossClient.confirmBillingKeyDeletion(statusCode: 200, body: Data()) }
        for status in [202, 204, 400, 500] {
            #expect(throws: (any Error).self) { try HTTPTossClient.confirmBillingKeyDeletion(statusCode: status, body: Data()) }
        }
        let error = Data("{\"code\":\"INVALID_BILL_KEY_REQUEST\"}".utf8)
        #expect(throws: (any Error).self) { try HTTPTossClient.confirmBillingKeyDeletion(statusCode: 200, body: error) }
    }
}
