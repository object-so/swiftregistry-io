import FluentKit
import Foundation
import SQLKit

/// Never encode this model in an HTTP response: secrets are ciphertext, not public metadata.
public final class OrganizationSSO: Model, @unchecked Sendable {
    public static let schema = "organization_sso"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "protocol") public var protocolName: String
    @Field(key: "enabled") public var enabled: Bool
    @Field(key: "enforced") public var enforced: Bool
    @Field(key: "issuer") public var issuer: String
    @Field(key: "client_id") public var clientID: String
    @OptionalField(key: "client_secret") public var clientSecret: Data?
    @Field(key: "discovery_url") public var discoveryURL: String
    @OptionalField(key: "metadata_url") public var metadataURL: String?
    @OptionalField(key: "idp_certificate_pem") public var idpCertificatePEM: String?
    @OptionalField(key: "verified_domain") public var verifiedDomain: String?
    @Field(key: "allowed_domains") public var allowedDomains: [String]
    /// Changes invalidate outstanding login attempts, including disabled/re-enabled configurations.
    @Field(key: "revision") public var revision: UUID
    public init() {}
}

/// Separate request state: PKCE verifier is encrypted; browser binding and state are hashed.
public final class SSOAttempt: Model, @unchecked Sendable {
    public static let schema = "sso_attempts"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "revision") public var revision: UUID
    @Field(key: "state_hash") public var stateHash: String
    @Field(key: "binding_hash") public var bindingHash: String
    @Field(key: "nonce") public var nonce: String
    @Field(key: "verifier") public var verifier: Data
    @Field(key: "expires_at") public var expiresAt: Date
    public init() {}
}

public struct CreateOrganizationSSO: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(OrganizationSSO.schema).id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("protocol", .string, .required).field("enabled", .bool, .required).field("enforced", .bool, .required)
            .field("issuer", .string, .required).field("client_id", .string, .required).field("client_secret", .data)
            .field("discovery_url", .string, .required).field("metadata_url", .string).field("idp_certificate_pem", .string)
            .field("verified_domain", .string).field("allowed_domains", .array(of: .string), .required)
            .field("revision", .uuid, .required).unique(on: "organization_id").create()
        try await database.schema(SSOAttempt.schema).id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("revision", .uuid, .required).field("state_hash", .string, .required)
            .field("binding_hash", .string, .required).field("nonce", .string, .required)
            .field("verifier", .data, .required).field("expires_at", .datetime, .required)
            .unique(on: "state_hash").create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("ALTER TABLE organization_sso ADD CONSTRAINT sso_protocol CHECK (protocol IN ('oidc', 'saml')), ADD CONSTRAINT sso_enforced_enabled CHECK (NOT enforced OR enabled)").run()
            try await sql.raw("CREATE INDEX sso_attempt_expiry ON sso_attempts (expires_at)").run()
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(SSOAttempt.schema).delete()
        try await database.schema(OrganizationSSO.schema).delete()
    }
}
