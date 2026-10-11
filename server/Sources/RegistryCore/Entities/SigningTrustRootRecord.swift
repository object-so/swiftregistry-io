import FluentKit
import Foundation
import SQLKit

/// 조직에 속한 서명 메타데이터. 인증서 검증은 CertificateVerifier 에 위임한다.
public final class SigningTrustRootRecord: Model, @unchecked Sendable {
    public static let schema = "signing_trust_roots"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "name") public var name: String
    @Field(key: "fingerprint") public var fingerprint: String
    @Field(key: "der") public var der: Data
    @Field(key: "subject") public var subject: String
    @Field(key: "not_before") public var notBefore: Date
    @Field(key: "not_after") public var notAfter: Date
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?
    public init() {}
    public init(organizationID: UUID, root: TrustRoot) {
        self.$organization.id = organizationID
        name = root.name; fingerprint = root.fingerprint; der = Data(root.derEncoded)
        subject = root.subject; notBefore = root.notBefore; notAfter = root.notAfter
    }
}

public struct CreateSigningTrustRoot: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(SigningTrustRootRecord.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("name", .string, .required)
            .field("fingerprint", .string, .required)
            .field("der", .data, .required)
            .field("subject", .string, .required)
            .field("not_before", .datetime, .required)
            .field("not_after", .datetime, .required)
            .field("created_at", .datetime)
            .unique(on: "organization_id", "fingerprint")
            .unique(on: "organization_id", "name")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("ALTER TABLE signing_trust_roots ADD CONSTRAINT signing_trust_roots_fingerprint_sha256 CHECK (fingerprint ~ '^[0-9a-f]{64}$')").run()
            try await sql.raw("ALTER TABLE signing_trust_roots ADD CONSTRAINT signing_trust_root_name CHECK (length(btrim(name)) BETWEEN 1 AND 100)").run()
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(SigningTrustRootRecord.schema).delete()
    }
}
