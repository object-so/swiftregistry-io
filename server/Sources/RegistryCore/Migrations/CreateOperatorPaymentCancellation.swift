import FluentKit
import Foundation
import SQLKit

public final class OperatorPaymentCancellation: Model, @unchecked Sendable {
    public static let schema = "operator_payment_cancellations"

    @ID(key: .id) public var id: UUID?
    @Field(key: "attempt_id") public var attemptID: UUID
    @Field(key: "actor_id") public var actorID: UUID
    @Field(key: "amount_won") public var amountWon: Int
    @Field(key: "expected_balance_won") public var expectedBalanceWon: Int
    @Field(key: "credential_id") public var credentialID: String
    @Field(key: "created_at") public var createdAt: Date
    @Field(key: "rejected") public var rejected: Bool
    @OptionalField(key: "completed_at") public var completedAt: Date?

    public init() { rejected = false }
}

public struct CreateOperatorPaymentCancellation: AsyncMigration {
    public init() {}

    private enum MigrationError: Error { case sqlRequired }

    public func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { throw MigrationError.sqlRequired }
        try await sql.raw("""
            CREATE TABLE operator_payment_cancellations (
                id uuid PRIMARY KEY,
                attempt_id uuid NOT NULL,
                actor_id uuid NOT NULL,
                amount_won bigint NOT NULL CHECK (amount_won > 0),
                expected_balance_won bigint NOT NULL CHECK (expected_balance_won >= amount_won),
                credential_id text NOT NULL,
                created_at timestamptz NOT NULL,
                rejected boolean NOT NULL DEFAULT false,
                completed_at timestamptz,
                CHECK (NOT rejected OR completed_at IS NOT NULL)
            )
            """).run()
        try await sql.raw("""
            CREATE UNIQUE INDEX operator_payment_cancellation_pending
            ON operator_payment_cancellations (attempt_id) WHERE completed_at IS NULL
            """).run()
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(OperatorPaymentCancellation.schema).delete()
    }
}
