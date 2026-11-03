import FluentKit
import Foundation

public final class VulnerabilityFinding: Model, @unchecked Sendable {
    public static let schema = "vulnerability_findings"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "release_id") public var release: Release
    @Field(key: "osv_id") public var osvID: String
    @Field(key: "summary") public var summary: String
    @Field(key: "severity") public var severity: String
    @Field(key: "fetched_at") public var fetchedAt: Date
    public init() {}
}

public final class ReleaseDependencyDocument: Model, @unchecked Sendable {
    public static let schema = "release_dependency_documents"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "release_id") public var release: Release
    @Field(key: "content") public var content: String
    public init() {}
}

public final class ReleaseScanStatus: Model, @unchecked Sendable {
    public static let schema = "release_scan_statuses"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "release_id") public var release: Release
    @Field(key: "status") public var status: String
    @Field(key: "fetched_at") public var fetchedAt: Date
    public init() {}
}

public final class OrganizationWebhook: Model, @unchecked Sendable {
    public static let schema = "organization_webhooks"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "url") public var url: String
    @Field(key: "encrypted_secret") public var encryptedSecret: Data
    @Field(key: "events") public var events: [String]
    @Field(key: "enabled") public var enabled: Bool
    @Field(key: "failure_count") public var failureCount: Int
    public init() {}
}

public final class WebhookDelivery: Model, @unchecked Sendable {
    public static let schema = "webhook_deliveries"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "webhook_id") public var webhook: OrganizationWebhook
    @Field(key: "event") public var event: String
    @Field(key: "payload") public var payload: String
    @Field(key: "status") public var status: String
    @Field(key: "attempts") public var attempts: Int
    @Field(key: "next_attempt_at") public var nextAttemptAt: Date
    @OptionalField(key: "response_code") public var responseCode: Int?
    public init() {}
}

public final class NotificationPreference: Model, @unchecked Sendable {
    public static let schema = "notification_preferences"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "user_id") public var user: User
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "event") public var event: String
    @Field(key: "email") public var email: Bool
    public init() {}
}

public final class NotificationEvent: Model, @unchecked Sendable {
    public static let schema = "notification_events"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "event") public var event: String
    @Field(key: "dedup_key") public var dedupKey: String
    @Field(key: "payload") public var payload: String
    @Field(key: "created_at") public var createdAt: Date
    public init() {}
}

public final class NotificationEmailDelivery: Model, @unchecked Sendable {
    public static let schema = "notification_email_deliveries"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "event_id") public var event: NotificationEvent
    @Parent(key: "user_id") public var user: User
    @Field(key: "status") public var status: String
    @Field(key: "attempts") public var attempts: Int
    @Field(key: "next_attempt_at") public var nextAttemptAt: Date
    public init() {}
}

