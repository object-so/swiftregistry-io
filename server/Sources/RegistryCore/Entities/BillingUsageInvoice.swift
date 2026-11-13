import FluentKit
import Foundation

/// Issued usage debt is separate from a provider's payment receipt and survives organization deletion.
public final class BillingUsageInvoice: Model, @unchecked Sendable {
    public static let schema = "billing_usage_invoices"
    @ID(key: .id) public var id: UUID?
    @Field(key: "organization_id") public var organizationID: UUID
    @Field(key: "environment") public var environment: String
    @OptionalField(key: "usage_authorization_id") public var usageAuthorizationID: UUID?
    @Field(key: "period") public var period: String
    @Field(key: "revision") public var revision: Int
    @Field(key: "period_start") public var periodStart: Date
    @Field(key: "period_end") public var periodEnd: Date
    @Field(key: "transfer_bytes") public var transferBytes: Int64
    @Field(key: "included_bytes") public var includedBytes: Int64
    @Field(key: "rate_per_gb_won") public var ratePerGBWon: Int
    @Field(key: "previous_amount_won") public var previousAmountWon: Int
    @Field(key: "amount_won") public var amountWon: Int
    @Field(key: "collected_won") public var collectedWon: Int
    @Field(key: "credited_won") public var creditedWon: Int
    @Field(key: "issued_at") public var issuedAt: Date
    public init() { collectedWon = 0; creditedWon = 0 }
}
