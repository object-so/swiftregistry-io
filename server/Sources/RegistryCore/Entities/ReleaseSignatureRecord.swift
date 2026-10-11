import FluentKit
import Foundation
import SQLKit

/// 검증을 통과한 릴리스 서명. 원본 서명과 검증 시점의 서명자 식별 정보를 불변으로 보관한다.
public final class ReleaseSignatureRecord: Model, @unchecked Sendable {
    public static let schema = "release_signatures"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "release_id") public var release: Release
    @Field(key: "format") public var format: String
    @Field(key: "archive_signature") public var archiveSignature: Data
    @OptionalField(key: "metadata_signature") public var metadataSignature: Data?
    @Field(key: "signer_fingerprint") public var signerFingerprint: String
    @Field(key: "signer_public_key_fingerprint") public var signerPublicKeyFingerprint: String
    @Field(key: "signer_subject") public var signerSubject: String
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?
    public init() {}
    public init(releaseID: UUID, format: String, archiveSignature: Data, metadataSignature: Data?, signer: SigningCertificate) {
        self.$release.id = releaseID
        self.format = format; self.archiveSignature = archiveSignature; self.metadataSignature = metadataSignature
        signerFingerprint = signer.fingerprint; signerPublicKeyFingerprint = signer.publicKeyFingerprint; signerSubject = signer.subject
    }
    public var signing: ResourceSigning {
        ResourceSigning(signatureBase64Encoded: archiveSignature.base64EncodedString(), signatureFormat: format)
    }
}

public struct CreateReleaseSignature: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(ReleaseSignatureRecord.schema)
            .id()
            .field("release_id", .uuid, .required, .references(Release.schema, "id", onDelete: .cascade))
            .field("format", .string, .required)
            .field("archive_signature", .data, .required)
            .field("metadata_signature", .data)
            .field("signer_fingerprint", .string, .required)
            .field("signer_public_key_fingerprint", .string, .required)
            .field("signer_subject", .string, .required)
            .field("created_at", .datetime)
            .unique(on: "release_id")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("ALTER TABLE release_signatures ADD CONSTRAINT release_signature_valid CHECK (format = 'cms-1.0.0' AND octet_length(archive_signature) BETWEEN 1 AND 65536 AND (metadata_signature IS NULL OR octet_length(metadata_signature) BETWEEN 1 AND 65536) AND signer_fingerprint ~ '^[0-9a-f]{64}$' AND signer_public_key_fingerprint ~ '^[0-9a-f]{64}$')").run()
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(ReleaseSignatureRecord.schema).delete()
    }
}
