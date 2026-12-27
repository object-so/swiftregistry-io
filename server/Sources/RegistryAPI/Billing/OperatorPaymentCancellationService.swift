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

    // 결제사 요청 제한 시간 10초보다 충분히 길게 두어 늦은 원 요청과 겹치지 않게 한다.
    static let closureDelay: TimeInterval = 30 * 60

    private struct Closure: Sendable {
        let actor: UUID
        let now: Date
        let expiresAt: Date
        let authorize: @Sendable (any Database) async throws -> Bool
    }

    static func close(_ id: UUID, actor: UUID, database: any Database, client: any TossClient, now: Date = Date(),
                      expiresAt: Date, authorize: @escaping @Sendable (any Database) async throws -> Bool) async throws -> Status {
        let closure = Closure(actor: actor, now: now, expiresAt: expiresAt, authorize: authorize)
        return try await resolve(id, database: database, client: client, closure: closure, authorizeSubmission: nil)
    }

    static func resolve(_ id: UUID, database: any Database, client: any TossClient,
                        authorizeSubmission: (@Sendable () async throws -> Bool)? = nil) async throws -> Status {
        try await resolve(id, database: database, client: client, closure: nil, authorizeSubmission: authorizeSubmission)
    }

    private static func resolve(_ id: UUID, database: any Database, client: any TossClient,
                                closure: Closure?,
                                authorizeSubmission: (@Sendable () async throws -> Bool)?) async throws -> Status {
        guard let operation = try await OperatorPaymentCancellation.find(id, on: database),
              operation.credentialID == client.credentialID,
              let attempt = try await BillingPaymentAttempt.find(operation.attemptID, on: database) else { throw Abort(.notFound) }
        if operation.completedAt != nil { return operation.rejected ? .rejected : .providerConfirmed }
        if let closure, closure.now.timeIntervalSince(operation.createdAt) < closureDelay { return .pending }
        let frozen = try BillingReconciliation.request(attempt)
        guard attempt.completed, attempt.environment == client.environment,
              frozen.environment == client.environment, frozen.credentialID == client.credentialID,
              frozen.organizationID == attempt.$organization.id, frozen.orderID == attempt.orderID,
              let current = try await lookup(frozen.orderID, client: client, closing: closure != nil),
              BillingReconciliation.valid(current, for: frozen, client: client) else { return .pending }

        var receipt = current
        if !matches(receipt, operationID: id, amount: operation.amountWon) {
            // 결제사 잔액이 다르면 거부로 끝내도 내부 잔액이 낡은 상태이므로 재대사를 예약한다.
            let stale = current.balanceAmount != attempt.balanceWon
            if let closure {
                guard current.cancels?.contains(where: { $0.cancelReason == reference(id) }) != true else { return .pending }
                return try await record(id, organizationID: frozen.organizationID, rejected: true, reconcile: stale, database: database,
                                        closure: closure)
            }
            guard let authorizeSubmission, client.environment != "live" || Environment.get("OPERATOR_PAYMENT_LIVE_CANCEL_ENABLED") == "true" else {
                return .pending
            }
            if current.balanceAmount != operation.expectedBalanceWon || !["DONE", "PARTIAL_CANCELED"].contains(current.status) {
                return try await record(id, organizationID: frozen.organizationID, rejected: true, reconcile: stale, database: database)
            }
            guard try await authorizeSubmission() else {
                return try await record(id, organizationID: frozen.organizationID, rejected: true, reconcile: stale, database: database)
            }
            receipt = try await client.cancelOperatorPayment(paymentKey: current.paymentKey, operationID: id,
                amount: operation.amountWon, expectedBalance: operation.expectedBalanceWon)
        }
        guard receipt.paymentKey == current.paymentKey, BillingReconciliation.valid(receipt, for: frozen, client: client),
              matches(receipt, operationID: id, amount: operation.amountWon),
              receipt.balanceAmount <= operation.expectedBalanceWon - operation.amountWon else { return .pending }

        return try await record(id, organizationID: frozen.organizationID, rejected: false, reconcile: true, database: database, closure: closure)
    }

    private static func lookup(_ order: String, client: any TossClient, closing: Bool) async throws -> TossPayment? {
        if closing { return try? await client.payment(orderId: order) }
        return try await client.payment(orderId: order)
    }

    private static func record(_ id: UUID, organizationID: UUID, rejected: Bool, reconcile: Bool, database: any Database,
                               closure: Closure? = nil) async throws -> Status {
        return try await database.transaction { tx in
            try await BillingController.lock(organizationID, on: tx)
            // Keep the operator account and session locked through the audited write.
            // A confirmed provider effect must still reconcile after a revocation.
            if rejected, let closure {
                guard closure.expiresAt > Date(), try await closure.authorize(tx) else { return .pending }
            }
            guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            _ = try await sql.raw("SELECT id FROM operator_payment_cancellations WHERE id = \(bind: id) FOR UPDATE").all()
            guard let saved = try await OperatorPaymentCancellation.find(id, on: tx),
                  let row = try await BillingPaymentAttempt.find(saved.attemptID, on: tx) else { throw Abort(.conflict) }
            if saved.completedAt != nil { return saved.rejected ? .rejected : .providerConfirmed }
            if reconcile {
                row.reconciliationPending = true
                row.lastLookupAt = nil
                try await row.update(on: tx)
            }
            saved.rejected = rejected
            saved.completedAt = Date()
            try await saved.update(on: tx)
            let event = OperatorAuditEvent()
            event.actorID = closure?.actor ?? saved.actorID
            event.subjectID = id
            event.action = rejected ? "operator.payment.cancellation-rejected-before-submit" : "operator.payment.cancellation-confirmed"
            if rejected, closure != nil { event.action = "operator.payment.cancellation-closed-unapplied" }
            event.outcome = rejected ? "denied" : "success"
            event.createdAt = Date()
            try await event.create(on: tx)
            // Waiting on the operation or audit write must not extend a short-lived proof.
            if rejected, let closure, closure.expiresAt <= Date() { throw Abort(.unauthorized) }
            return rejected ? .rejected : .providerConfirmed
        }
    }

    private static func reference(_ id: UUID) -> String { "sr_cancel_" + id.uuidString.lowercased() }

    static func matches(_ receipt: TossPayment, operationID: UUID, amount: Int) -> Bool {
        let reference = Self.reference(operationID)
        return receipt.cancels?.contains {
            $0.cancelReason == reference && $0.cancelAmount == amount && $0.cancelStatus == "DONE" && !$0.transactionKey.isEmpty
        } == true
    }
}
