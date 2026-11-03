import FluentKit
import Foundation

/// 폐기 이력은 인증서 상태와 같은 트랜잭션에 기록한다. 같은 공개키의 재발급도 폐기된다.
public final class SigningCertificateRevocation: Model, @unchecked Sendable {
    public static let schema = "signing_certificate_revocations"
    @ID(key: .id) public var id: UUID?
    @Parent(key: "certificate_id") public var certificate: SigningCertificateRecord
    @Field(key: "reason") public var reason: String
    @Field(key: "revoked_at") public var revokedAt: Date
    public init() {}
    public init(certificateID: UUID, reason: String, revokedAt: Date = Date()) {
        self.$certificate.id = certificateID; self.reason = reason; self.revokedAt = revokedAt
    }
}

public struct CreateSigningCertificateRevocation: AsyncMigration {
    public init() {}
    public func prepare(on database: any Database) async throws {
        try await database.schema(SigningCertificateRevocation.schema).id()
            .field("certificate_id", .uuid, .required, .references(SigningCertificateRecord.schema, "id", onDelete: .cascade))
            .field("reason", .string, .required).field("revoked_at", .datetime, .required)
            .unique(on: "certificate_id").create()
        for certificate in try await SigningCertificateRecord.query(on: database).filter(\.$status == "revoked").all() {
            try await SigningCertificateRevocation(certificateID: certificate.requireID(), reason: "legacy revocation").create(on: database)
        }
    }
    public func revert(on database: any Database) async throws {
        try await database.schema(SigningCertificateRevocation.schema).delete()
    }
}
