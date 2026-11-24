import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

enum OperatorPaymentCancellationService {
    enum Status: String {
        case pending, rejected
        case providerConfirmed = "provider_confirmed"
    }

    static func resolve(_ id: UUID, database: any Database, client: any TossClient,
                        authorizeSubmission: (@Sendable () async throws -> Bool)? = nil) async throws -> Status {
        guard let operation = try await OperatorPaymentCancellation.find(id, on: database),
              operation.credentialID == client.credentialID,
              let attempt = try await BillingPaymentAttempt.find(operation.attemptID, on: database) else { throw Abort(.notFound) }
        if operation.completedAt != nil { return operation.rejected ? .rejected : .providerConfirmed }
        let frozen = try BillingReconciliation.request(attempt)
        guard attempt.completed, attempt.environment == client.environment,
              frozen.environment == client.environment, frozen.credentialID == client.credentialID,
              frozen.organizationID == attempt.$organization.id, frozen.orderID == attempt.orderID,
              let current = try await client.payment(orderId: frozen.orderID),
              BillingReconciliation.valid(current, for: frozen, client: client) else { return .pending }

        var receipt = current
        if !matches(receipt, operationID: id, amount: operation.amountWon) {
            guard let authorizeSubmission, client.environment != "live" || Environment.get("OPERATOR_PAYMENT_LIVE_CANCEL_ENABLED") == "true" else {
                return .pending
            }
            if current.balanceAmount != operation.expectedBalanceWon || !["DONE", "PARTIAL_CANCELED"].contains(current.status) {
                return try await record(id, organizationID: frozen.organizationID, rejected: true, database: database)
            }
            guard try await authorizeSubmission() else {
                return try await record(id, organizationID: frozen.organizationID, rejected: true, database: database)
            }
            receipt = try await client.cancelOperatorPayment(paymentKey: current.paymentKey, operationID: id,
                amount: operation.amountWon, expectedBalance: operation.expectedBalanceWon)
        }
        guard receipt.paymentKey == current.paymentKey, BillingReconciliation.valid(receipt, for: frozen, client: client),
              matches(receipt, operationID: id, amount: operation.amountWon),
              receipt.balanceAmount <= operation.expectedBalanceWon - operation.amountWon else { return .pending }

        return try await record(id, organizationID: frozen.organizationID, rejected: false, database: database)
    }

    private static func record(_ id: UUID, organizationID: UUID, rejected: Bool, database: any Database) async throws -> Status {
        return try await database.transaction { tx in
            try await BillingController.lock(organizationID, on: tx)
            guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            _ = try await sql.raw("SELECT id FROM operator_payment_cancellations WHERE id = \(bind: id) FOR UPDATE").all()
            guard let saved = try await OperatorPaymentCancellation.find(id, on: tx),
                  let row = try await BillingPaymentAttempt.find(saved.attemptID, on: tx) else { throw Abort(.conflict) }
            if saved.completedAt != nil { return saved.rejected ? .rejected : .providerConfirmed }
            if !rejected {
                row.reconciliationPending = true
                row.lastLookupAt = nil
                try await row.update(on: tx)
            }
            saved.rejected = rejected
            saved.completedAt = Date()
            try await saved.update(on: tx)
            let event = OperatorAuditEvent()
            event.actorID = saved.actorID
            event.subjectID = id
            event.action = rejected ? "operator.payment.cancellation-rejected-before-submit" : "operator.payment.cancellation-confirmed"
            event.outcome = rejected ? "denied" : "success"
            event.createdAt = Date()
            try await event.create(on: tx)
            return rejected ? .rejected : .providerConfirmed
        }
    }

    static func matches(_ receipt: TossPayment, operationID: UUID, amount: Int) -> Bool {
        let reference = "sr_cancel_" + operationID.uuidString.lowercased()
        return receipt.cancels?.contains {
            $0.cancelReason == reference && $0.cancelAmount == amount && $0.cancelStatus == "DONE" && !$0.transactionKey.isEmpty
        } == true
    }
}
