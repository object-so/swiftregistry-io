import FluentKit
import Foundation
import SQLKit

public final class BillingConfirmation: Model, @unchecked Sendable {
    public static let schema = "billing_confirmations"
    @ID(key: .id) public var id: UUID?
    // Keep pending provider cleanup reachable when an organization or account is deleted.
    @Field(key: "organization_id") public var organizationID: UUID
    @OptionalField(key: "actor_id") public var actorID: UUID?
    @Field(key: "registration_hash") public var registrationHash: String
    @Field(key: "input_json") public var inputJSON: String
    @OptionalField(key: "auth_key") public var authKey: String?
    @OptionalField(key: "billing_key") public var billingKey: String?
    @OptionalField(key: "payment_method") public var paymentMethod: String?
    @OptionalField(key: "merchant_id") public var merchantID: String?
    @Field(key: "state") public var state: String
    @Field(key: "created_at") public var createdAt: Date
    @Field(key: "expires_at") public var expiresAt: Date
    @OptionalField(key: "cleanup_attempted_at") public var cleanupAttemptedAt: Date?
    public init() {}
}

public struct CreateBillingConfirmation: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(BillingConfirmation.schema).id()
            .field("organization_id", .uuid, .required)
            .field("actor_id", .uuid)
            .field("registration_hash", .string, .required)
            .field("input_json", .string, .required)
            .field("auth_key", .string)
            .field("billing_key", .string)
            .field("payment_method", .string)
            .field("merchant_id", .string)
            .field("state", .string, .required)
            .field("created_at", .datetime, .required)
            .field("expires_at", .datetime, .required)
            .field("cleanup_attempted_at", .datetime)
            .unique(on: "organization_id", "actor_id", "registration_hash")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("ALTER TABLE billing_confirmations ADD CONSTRAINT system_cleanup_actor CHECK (actor_id IS NOT NULL OR state IN ('cleanup','closed'))").run()
            try await sql.raw("""
                CREATE INDEX billing_confirmation_cleanup_due ON billing_confirmations
                ((input_json::jsonb->>'environment'), cleanup_attempted_at NULLS FIRST, expires_at, id)
                WHERE state IN ('issuing', 'ready', 'cleanup')
                """).run()
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(BillingConfirmation.schema).delete()
    }
}
