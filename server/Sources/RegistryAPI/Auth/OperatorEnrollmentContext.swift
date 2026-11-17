import Foundation
import RegistryCore

struct OperatorEnrollmentContext: Codable, Sendable {
    let version: Int
    let invitationID: UUID
    let operatorID: UUID
    let role: OperatorRole
    let origin: String
    let relyingPartyID: String
    let expiresAt: Date
    var localGeneration: Int? = nil
}
