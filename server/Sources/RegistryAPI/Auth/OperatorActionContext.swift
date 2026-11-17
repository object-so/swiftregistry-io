import Foundation
import RegistryCore

enum OperatorSensitiveAction: Codable, Equatable, Sendable {
    case invite(email: String, role: OperatorRole)
    case cancelInvitation(UUID)

    init(from decoder: any Decoder) throws {
        let fields = try [String: String](from: decoder)
        if fields["kind"] == "invite", Set(fields.keys) == ["kind", "email", "role"],
           let email = fields["email"], let rawRole = fields["role"], let role = OperatorRole(rawValue: rawRole),
           let validated = try? OperatorAccount(email: email, name: "Operator"), validated.email == email {
            self = .invite(email: email, role: role)
            return
        }
        if fields["kind"] == "cancelInvitation", Set(fields.keys) == ["kind", "invitationID"],
           let rawID = fields["invitationID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID) {
            self = .cancelInvitation(id)
            return
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid operator action"))
    }

    func encode(to encoder: any Encoder) throws {
        let fields: [String: String]
        switch self {
        case let .invite(email, role): fields = ["kind": "invite", "email": email, "role": role.rawValue]
        case let .cancelInvitation(id): fields = ["kind": "cancelInvitation", "invitationID": id.uuidString]
        }
        try fields.encode(to: encoder)
    }
}

struct OperatorActionContext: Codable, Sendable {
    let version: Int
    let operatorID: UUID
    let sessionHash: String
    let origin: String
    let action: OperatorSensitiveAction
    let expiresAt: Date

    init(operatorID: UUID, sessionHash: String, origin: OperatorOrigin, action: OperatorSensitiveAction, now: Date = Date()) throws {
        guard isOperatorTokenHash(sessionHash) else { throw Failure.invalid }
        if case let .invite(email, _) = action {
            let canonical = try OperatorAccount(email: email, name: "Operator").email
            guard canonical == email else { throw Failure.invalid }
        }
        version = 1
        self.operatorID = operatorID
        self.sessionHash = sessionHash
        self.origin = origin.origin
        self.action = action
        expiresAt = now.addingTimeInterval(300)
    }

    func matches(operatorID: UUID, sessionHash: String, origin: OperatorOrigin,
                 action: OperatorSensitiveAction, now: Date = Date()) -> Bool {
        version == 1 && self.operatorID == operatorID && self.origin == origin.origin &&
            self.action == action && expiresAt > now &&
            TokenHasher.constantTimeEquals(self.sessionHash, sessionHash)
    }

    enum Failure: Error { case invalid }
}
