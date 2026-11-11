import FluentKit
import Foundation

public final class ServiceAccount: Model, @unchecked Sendable {
    public static let schema = "service_accounts"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "name") public var name: String
    @OptionalParent(key: "created_by") public var creator: User?
    @OptionalField(key: "disabled_at") public var disabledAt: Date?
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?

    public init() {}
    public init(id: UUID? = nil, organizationID: UUID, name: String, createdBy: UUID? = nil) throws {
        guard !name.isEmpty, name.unicodeScalars.count <= 100,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.union(.newlines).contains($0) }) else {
            throw ServiceAccountError.invalidName
        }
        self.id = id; self.$organization.id = organizationID; self.name = name; self.$creator.id = createdBy
    }
}

public enum ServiceAccountError: Error, Equatable, Sendable {
    case invalidName, invalidHash, invalidScopes, invalidLifetime
}

public enum ServiceCredentialPolicy {
    public static let defaultLifetime: TimeInterval = 30 * 86400
    public static let maximumLifetime: TimeInterval = 90 * 86400
    public static let maximumOverlap: TimeInterval = 86400
}

public final class ServiceAccountCredential: Model, @unchecked Sendable {
    public static let schema = "service_account_credentials"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Parent(key: "service_account_id") public var serviceAccount: ServiceAccount
    @OptionalParent(key: "issued_by") public var issuer: User?
    @Field(key: "token_hash") public var tokenHash: String
    @Field(key: "scopes") public var scopesRaw: String
    @Field(key: "created_at") public var createdAt: Date
    @Field(key: "expires_at") public var expiresAt: Date
    @OptionalField(key: "revoked_at") public var revokedAt: Date?
    @OptionalField(key: "last_used_at") public var lastUsedAt: Date?
    @OptionalField(key: "last_used_ip") public var lastUsedIP: String?

    public init() {}
    public init(id: UUID? = nil, organizationID: UUID, serviceAccountID: UUID, issuedBy: UUID? = nil,
                tokenHash: String, scopes: [TokenScope], issuedAt: Date = Date(), expiresAt: Date? = nil) throws {
        guard Checksum.isSHA256Hex(tokenHash) else { throw ServiceAccountError.invalidHash }
        guard !scopes.isEmpty, scopes.allSatisfy({ [.packageRead, .packagePublish, .packageAdmin].contains($0) }) else {
            throw ServiceAccountError.invalidScopes
        }
        let expires = expiresAt ?? issuedAt.addingTimeInterval(ServiceCredentialPolicy.defaultLifetime)
        let lifetime = expires.timeIntervalSince(issuedAt)
        guard issuedAt.timeIntervalSince1970.isFinite, expires.timeIntervalSince1970.isFinite,
              lifetime > 0, lifetime <= ServiceCredentialPolicy.maximumLifetime else { throw ServiceAccountError.invalidLifetime }
        self.id = id; self.$organization.id = organizationID; self.$serviceAccount.id = serviceAccountID; self.$issuer.id = issuedBy
        self.tokenHash = tokenHash; self.scopesRaw = Set(scopes).map(\.rawValue).sorted().joined(separator: ",")
        self.createdAt = issuedAt; self.expiresAt = expires
    }

    public var scopes: [TokenScope] {
        let parts = scopesRaw.split(separator: ",", omittingEmptySubsequences: false)
        let parsed = parts.compactMap { TokenScope(rawValue: String($0)) }
        guard !parsed.isEmpty, parsed.count == parts.count,
              parsed.allSatisfy({ [.packageRead, .packagePublish, .packageAdmin].contains($0) }) else { return [] }
        return parsed
    }
}
