import FluentKit
import Foundation
import SQLKit

/// 정책은 패키지당 하나이며 owner 가 전체 교체하거나 제거할 수 있다.
public final class PackageSigningPolicyRecord: Model, @unchecked Sendable {
    public static let schema = "package_signing_policies"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "package_id") public var package: Package
    @Field(key: "require_signature") public var requireSignature: Bool
    @Field(key: "enforcement") public var enforcement: String
    @Field(key: "allowed_signers") public var allowedSigners: [String]
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) public var updatedAt: Date?
    public init() {}
    public init(packageID: UUID, policy: AllowedSignerPolicy) throws {
        self.$package.id = packageID
        try replace(with: policy)
    }
    public func replace(with policy: AllowedSignerPolicy) throws {
        guard policy.allowedSigners.count <= 100 else { throw SigningValidationError.invalidFingerprint }
        allowedSigners = try policy.allowedSigners.map { try CertificateVerifier.normalizeFingerprint($0) }.sorted()
        requireSignature = policy.requireSignature
        enforcement = policy.enforcement.rawValue
    }
    public func policy() throws -> AllowedSignerPolicy {
        guard let enforcement = AllowedSignerPolicy.Enforcement(rawValue: enforcement) else { throw SigningValidationError.invalidFingerprint }
        return AllowedSignerPolicy(requireSignature: requireSignature, allowedSigners: Set(allowedSigners), enforcement: enforcement)
    }
}

public struct CreatePackageSigningPolicy: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(PackageSigningPolicyRecord.schema)
            .id()
            .field("package_id", .uuid, .required, .references(Package.schema, "id", onDelete: .cascade))
            .field("require_signature", .bool, .required)
            .field("enforcement", .string, .required)
            .field("allowed_signers", .array(of: .string), .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "package_id")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("ALTER TABLE package_signing_policies ADD CONSTRAINT package_signing_policy_valid CHECK (enforcement IN ('warn', 'reject') AND cardinality(allowed_signers) <= 100)").run()
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(PackageSigningPolicyRecord.schema).delete()
    }
}
