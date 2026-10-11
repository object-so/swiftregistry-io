import FluentKit
import Foundation
import SQLKit

/// 조직에 속한 서명 메타데이터. 인증서 검증은 CertificateVerifier 에 위임한다.
public final class SigningCertificateRecord: Model, @unchecked Sendable {
    public static let schema = "signing_certificates"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "organization_id") public var organization: Organization
    @Field(key: "fingerprint") public var fingerprint: String
    @Field(key: "public_key_fingerprint") public var publicKeyFingerprint: String
    @Field(key: "subject") public var subject: String
    @Field(key: "issuer") public var issuer: String
    @Field(key: "not_before") public var notBefore: Date
    @Field(key: "not_after") public var notAfter: Date
    @Field(key: "status") public var status: String
    @Field(key: "kind") public var kind: String
    @Field(key: "pem") public var pem: String
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?
    public init() {}
    public init(organizationID: UUID, signer: SigningCertificate, pem: String) {
        self.$organization.id = organizationID
        fingerprint = signer.fingerprint; publicKeyFingerprint = signer.publicKeyFingerprint
        subject = signer.subject; issuer = signer.issuer
        notBefore = signer.notBefore; notAfter = signer.notAfter
        status = signer.status.rawValue; kind = signer.kind.rawValue; self.pem = pem
    }
}

public struct CreateSigningCertificate: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(SigningCertificateRecord.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("fingerprint", .string, .required)
            .field("public_key_fingerprint", .string, .required)
            .field("subject", .string, .required)
            .field("issuer", .string, .required)
            .field("not_before", .datetime, .required)
            .field("not_after", .datetime, .required)
            .field("status", .string, .required)
            .field("kind", .string, .required)
            .field("pem", .string, .required)
            .field("created_at", .datetime)
            .unique(on: "organization_id", "fingerprint")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("ALTER TABLE signing_certificates ADD CONSTRAINT signing_certificates_fingerprint_sha256 CHECK (fingerprint ~ '^[0-9a-f]{64}$')").run()
            try await sql.raw("ALTER TABLE signing_certificates ADD CONSTRAINT signing_certificates_public_key_fingerprint_sha256 CHECK (public_key_fingerprint ~ '^[0-9a-f]{64}$')").run()
            try await sql.raw("CREATE INDEX signing_certificates_public_key ON signing_certificates (organization_id, public_key_fingerprint)").run()
            try await sql.raw("ALTER TABLE signing_certificates ADD CONSTRAINT signing_certificate_status CHECK (status IN ('active', 'revoked', 'blocked'))").run()
            try await sql.raw("ALTER TABLE signing_certificates ADD CONSTRAINT signing_certificate_kind CHECK (kind IN ('publisherSignature', 'registryAttestation'))").run()
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(SigningCertificateRecord.schema).delete()
    }
}
