import FluentKit
import Foundation

public final class BillingWebhookEvent: Model, @unchecked Sendable {
    public static let schema = "billing_webhook_events"
    @ID(key: .id) public var id: UUID?
    @Field(key: "event_id") public var eventID: String
    @Field(key: "received_at") public var receivedAt: Date
    public init() {}
}

/// Durable order identity survives an ambiguous provider response and process restarts.
public final class BillingPaymentAttempt: Model, @unchecked Sendable {
    public static let schema = "billing_payment_attempts"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "order_id") public var orderID: String
    @Field(key: "period_start") public var periodStart: Date
    @Field(key: "period_end") public var periodEnd: Date
    @Field(key: "completed") public var completed: Bool
    @Field(key: "payment_status") public var paymentStatus: String
    @OptionalField(key: "last_event_at") public var lastEventAt: Date?
    @OptionalField(key: "balance_won") public var balanceWon: Int?
    @Field(key: "amount_won") public var amountWon: Int
    @OptionalField(key: "environment") public var environment: String?
    @OptionalField(key: "request_json") public var requestJSON: String?
    @OptionalField(key: "provider_receipt") public var providerReceipt: String?
    @OptionalField(key: "lease_token") public var leaseToken: UUID?
    @OptionalField(key: "lease_until") public var leaseUntil: Date?
    @OptionalField(key: "last_lookup_at") public var lastLookupAt: Date?
    @OptionalField(key: "last_charge_at") public var lastChargeAt: Date?
    @Field(key: "reconciliation_pending") public var reconciliationPending: Bool
    public init() { paymentStatus = "pending"; amountWon = 9900; reconciliationPending = true }
}

public struct CreateBillingWebhookEvent: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(BillingWebhookEvent.schema).id()
            .field("event_id", .string, .required).field("received_at", .datetime, .required)
            .unique(on: "event_id").create()
        try await database.schema(BillingPaymentAttempt.schema).id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("order_id", .string, .required).field("period_start", .datetime, .required)
            .field("period_end", .datetime, .required).field("completed", .bool, .required)
            .unique(on: "order_id").create()
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(BillingPaymentAttempt.schema).delete()
        try await database.schema(BillingWebhookEvent.schema).delete()
    }
}
