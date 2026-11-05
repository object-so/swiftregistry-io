import FluentKit
import Foundation

/// Durable queue. Terminal rows retain their staging key until deletion has been confirmed.
public final class PublishJob: Model, @unchecked Sendable {
    public static let schema = "publish_jobs"
    @ID(key: .id) public var id: UUID?
    @Field(key: "organization_id") public var organizationID: UUID
    @OptionalField(key: "actor_id") public var actorID: UUID?
    @Field(key: "scope") public var scope: String
    @Field(key: "name") public var name: String
    @Field(key: "version") public var version: String
    @Field(key: "state") public var state: String
    @Field(key: "input_json") public var inputJSON: String
    @OptionalField(key: "problem_json") public var problemJSON: String?
    @Field(key: "release_url") public var releaseURL: String
    @OptionalField(key: "staging_key") public var stagingKey: String?
    @Field(key: "attempts") public var attempts: Int
    @OptionalField(key: "lease") public var lease: UUID?
    @Field(key: "available_at") public var availableAt: Date
    @Field(key: "ready") public var ready: Bool
    @Field(key: "created_at") public var createdAt: Date
    @Field(key: "updated_at") public var updatedAt: Date
    @Field(key: "expires_at") public var expiresAt: Date
    public init() {}
}
