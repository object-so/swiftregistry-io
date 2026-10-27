import Foundation
import RegistryCore
import Vapor

struct SigningCertificateRequestResponse: Content, Sendable {
    let id: UUID
    let certificateID: UUID
    let fingerprint: String
    let publicKeyFingerprint: String
    let status: SigningApprovalStatus
    let certificateStatus: String
    let createdAt: Date
    let decidedAt: Date?

    init(_ request: SigningCertificateRequest, certificate: SigningCertificateRecord) throws {
        id = try request.requireID()
        certificateID = try certificate.requireID()
        fingerprint = certificate.fingerprint
        publicKeyFingerprint = certificate.publicKeyFingerprint
        status = request.status
        certificateStatus = certificate.status
        guard let created = request.createdAt else { throw SigningStoreError.invalidInput }
        createdAt = created
        decidedAt = request.decidedAt
    }
}

struct SigningCertificateDecisionInput: Content, Sendable {
    let decision: String

    func status() throws -> SigningApprovalStatus {
        switch decision {
        case "approve": return .approved
        case "reject": return .rejected
        default: throw SigningStoreError.invalidInput
        }
    }
}
