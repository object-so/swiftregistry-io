import FluentKit
import SQLKit

struct AllowPendingOperatorPaymentAudit: AsyncMigration {
    private enum Failure: Error { case sqlRequired }

    func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw Failure.sqlRequired }
        try await sql.raw("""
            ALTER TABLE operator_audit_events
            DROP CONSTRAINT operator_audit_events_outcome_check,
            ADD CONSTRAINT operator_payment_audit_outcome CHECK (
                outcome IN ('success', 'denied') OR
                (outcome = 'pending' AND action IN (
                    'operator.payment.cancellation-requested',
                    'operator.payment.reconciliation-requested',
                    'operator.payment.cancellation-closure-requested'
                ))
            )
            """).run()
    }

    func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw Failure.sqlRequired }
        // Preserve append-only history while enforcing the previous rule on new writes.
        try await sql.raw("""
            ALTER TABLE operator_audit_events
            DROP CONSTRAINT operator_payment_audit_outcome,
            ADD CONSTRAINT operator_audit_events_outcome_check CHECK (outcome IN ('success', 'denied')) NOT VALID
            """).run()
    }
}
