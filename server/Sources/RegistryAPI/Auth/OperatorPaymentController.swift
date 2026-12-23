import Fluent
import Foundation
import RegistryCore
import Vapor

extension OperatorAuthController {
    private struct PaymentLookup: Content { let attemptID: UUID }
    private struct CancellationLookup: Content { let operationID: UUID }

    struct OperatorPaymentSummary: Content {
        let attemptID: UUID
        let organizationID: UUID
        let amountWon: Int
        let balanceWon: Int?
        let paymentStatus: String
        let reconciliationPending: Bool
        let pendingOperationID: UUID?
        let cancellationEnabled: Bool
    }

    func lookupOperatorPayment(_ req: Request) async throws -> OperatorPaymentSummary {
        try AuthController.requireJSON(req)
        guard let actor = req.operatorActor, actor.roles.contains(.superadmin) else { throw Abort(.forbidden) }
        let input = try req.content.decode(PaymentLookup.self)
        return try await req.db.transaction { tx in
            guard let row = try await BillingPaymentAttempt.find(input.attemptID, on: tx) else { throw Abort(.notFound) }
            let pending = try await OperatorPaymentCancellation.query(on: tx)
                .filter(\.$attemptID == input.attemptID).filter(\.$completedAt == nil).first()
            let event = OperatorAuditEvent()
            event.actorID = actor.id
            event.subjectID = input.attemptID
            event.action = "operator.payment.read"
            event.outcome = "success"
            event.createdAt = Date()
            try await event.create(on: tx)
            let client = req.application.tossClient
            let enabled = client.map {
                $0.environment == row.environment &&
                    ($0.environment != "live" || Environment.get("OPERATOR_PAYMENT_LIVE_CANCEL_ENABLED") == "true")
            } ?? false
            return OperatorPaymentSummary(attemptID: input.attemptID, organizationID: row.$organization.id,
                amountWon: row.amountWon, balanceWon: row.balanceWon, paymentStatus: row.paymentStatus,
                reconciliationPending: row.reconciliationPending, pendingOperationID: pending?.id,
                cancellationEnabled: enabled && row.completed && !row.reconciliationPending &&
                    ["paid", "partial_canceled"].contains(row.paymentStatus) && pending == nil && (row.balanceWon ?? 0) > 0)
        }
    }

    func reconcileOperatorPayment(_ req: Request) async throws -> ActionResult {
        try AuthController.requireJSON(req)
        guard let actor = req.operatorActor, actor.roles.contains(.superadmin) else { throw Abort(.forbidden) }
        guard let client = req.application.tossClient else { throw Abort(.serviceUnavailable) }
        let input = try req.content.decode(CancellationLookup.self)
        try await Self.audit(actorID: actor.id, subjectID: input.operationID, action: "operator.payment.reconciliation-requested", outcome: "pending", on: req.db)
        let status = try await OperatorPaymentCancellationService.resolve(input.operationID, database: req.db, client: client)
        return ActionResult(invitationID: nil, operatorID: nil, operationID: input.operationID,
                            paymentCancellationStatus: status.rawValue)
    }
}
