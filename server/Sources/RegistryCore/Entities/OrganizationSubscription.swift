import FluentKit
import Foundation
import SQLKit

public enum SubscriptionStatus: String, Codable, Sendable {
    case active, pastDue = "past_due", canceled
}

public final class OrganizationSubscription: Model, @unchecked Sendable {
    public static let schema = "organization_subscriptions"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    @Field(key: "environment")
    public var environment: String

    @Field(key: "tier")
    public var tier: PlanTier

    @Field(key: "status")
    public var status: SubscriptionStatus

    @Field(key: "customer_key")
    public var customerKey: String

    @OptionalField(key: "billing_key")
    public var billingKey: String?
    @OptionalField(key: "billing_merchant_id") public var merchantID: String?
    @OptionalField(key: "billing_credential_id") public var credentialID: String?

    @OptionalField(key: "usage_authorization_id") public var usageAuthorizationID: UUID?
    @OptionalField(key: "usage_authorized_at") public var usageAuthorizedAt: Date?

    @Timestamp(key: "overage_enabled_at", on: .create) public var overageEnabledAt: Date?

    @Field(key: "current_period_start")
    public var currentPeriodStart: Date

    @Field(key: "current_period_end")
    public var currentPeriodEnd: Date

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    /// 해지는 결제 기간까지, 미납은 만료 후 3일까지 기존 등급을 유지한다.
    public func effectiveTier(now: Date = Date()) -> PlanTier {
        let end = status == .pastDue ? currentPeriodEnd.addingTimeInterval(3 * 86_400) : currentPeriodEnd
        return now < end ? tier : .free
    }

    public init() {}

    public init(organizationID: UUID, tier: PlanTier, status: SubscriptionStatus = .active,
                customerKey: String, billingKey: String? = nil, environment: String = "test", currentPeriodStart: Date, currentPeriodEnd: Date) {
        self.$organization.id = organizationID
        self.environment = environment
        self.tier = tier
        self.status = status
        self.customerKey = customerKey
        self.billingKey = billingKey
        let authorized = tier == .pro && status != .canceled && billingKey != nil
        usageAuthorizationID = authorized ? UUID() : nil
        usageAuthorizedAt = authorized ? currentPeriodStart : nil
        self.currentPeriodStart = currentPeriodStart
        self.currentPeriodEnd = currentPeriodEnd
    }
}

public struct CreateOrganizationSubscription: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(OrganizationSubscription.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("tier", .string, .required)
            .field("status", .string, .required)
            .field("customer_key", .string, .required)
            .field("billing_key", .string)
            .field("current_period_start", .datetime, .required)
            .field("current_period_end", .datetime, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "organization_id")
            .unique(on: "customer_key")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE organization_subscriptions
                ADD CONSTRAINT subscription_tier_known CHECK (tier IN ('free', 'pro', 'enterprise')),
                ADD CONSTRAINT subscription_status_known CHECK (status IN ('active', 'past_due', 'canceled')),
                ADD CONSTRAINT subscription_customer_key_length CHECK (char_length(customer_key) BETWEEN 22 AND 50),
                ADD CONSTRAINT subscription_period_order CHECK (current_period_end > current_period_start)
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(OrganizationSubscription.schema).delete()
    }
}
