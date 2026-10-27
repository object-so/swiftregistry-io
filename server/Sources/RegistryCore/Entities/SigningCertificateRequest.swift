import FluentKit
import Foundation
import SQLKit

public enum SigningApprovalStatus: String, Codable, Equatable, CaseIterable, Sendable {
    case pending, approved, rejected
}

/// The request references its certificate; tenant ownership comes from that certificate.
public final class SigningCertificateRequest: Model, @unchecked Sendable {
    public static let schema = "signing_certificate_requests"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "certificate_id") public var certificate: SigningCertificateRecord
    @Field(key: "status") public var status: SigningApprovalStatus
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?
    @OptionalField(key: "decided_at") public var decidedAt: Date?

    public init() {}
    public init(certificateID: SigningCertificateRecord.IDValue) {
        self.$certificate.id = certificateID
        status = .pending
        decidedAt = nil
    }
}

public struct CreateSigningCertificateRequest: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(SigningCertificateRequest.schema)
            .id()
            .field("certificate_id", .uuid, .required, .references(SigningCertificateRecord.schema, "id", onDelete: .cascade))
            .field("status", .string, .required)
            .field("created_at", .datetime, .required)
            .field("decided_at", .datetime)
            .unique(on: "certificate_id")
            .create()
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE signing_certificate_requests
                ADD CONSTRAINT signing_request_status_decision_time CHECK (
                    (status = 'pending' AND decided_at IS NULL)
                    OR (status IN ('approved', 'rejected') AND decided_at IS NOT NULL)
                )
                """).run()
            try await sql.raw("ALTER TABLE signing_certificate_requests ALTER COLUMN created_at SET DEFAULT now()").run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(SigningCertificateRequest.schema).delete()
    }
}
