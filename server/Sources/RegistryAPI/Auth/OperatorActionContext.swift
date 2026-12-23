import Foundation
import RegistryCore

enum OperatorActionKey: String, Codable, CaseIterable, Sendable {
    case invite
    case cancelInvitation
    case grantRole
    case revokeRole
    case exportAudit
    case quarantineRelease
    case restoreRelease
    case cancelPayment
    case closePaymentCancellation
    case activateTrustedPublisher
    case approveSupplyChainException
    case revokeSupplyChainException

    var requiredRole: OperatorRole {
        switch self {
        case .invite, .cancelInvitation, .grantRole, .revokeRole, .exportAudit, .cancelPayment, .closePaymentCancellation, .activateTrustedPublisher,
             .approveSupplyChainException, .revokeSupplyChainException: return .superadmin
        case .quarantineRelease, .restoreRelease: return .security
        }
    }

    var allowedRoles: [OperatorRole] {
        requiredRole == .superadmin ? [.superadmin] : [requiredRole, .superadmin]
    }

}

enum OperatorSensitiveAction: Codable, Equatable, Sendable {
    case activateTrustedPublisher(registrationID: UUID, epoch: UUID, reason: String)
    case approveSupplyChainException(SupplyChainExceptionApproval, reason: String)
    case revokeSupplyChainException(exceptionID: UUID, reason: String)
    case invite(email: String, role: OperatorRole)
    case cancelInvitation(UUID)
    case exportAudit(reason: String)
    case closePaymentCancellation(operationID: UUID, reason: String)
    case cancelPayment(attemptID: UUID, amount: Int, expectedBalance: Int, reason: String)
    case releaseQuarantine(releaseID: UUID, quarantined: Bool, reason: String)
    case changeRole(operatorID: UUID, role: OperatorRole, grant: Bool, reason: String)

    var key: OperatorActionKey {
        switch self {
        case .activateTrustedPublisher: return .activateTrustedPublisher
        case .approveSupplyChainException: return .approveSupplyChainException
        case .revokeSupplyChainException: return .revokeSupplyChainException
        case .invite: return .invite
        case .cancelInvitation: return .cancelInvitation
        case .exportAudit: return .exportAudit
        case .closePaymentCancellation: return .closePaymentCancellation
        case .cancelPayment: return .cancelPayment
        case let .releaseQuarantine(_, quarantined, _): return quarantined ? .quarantineRelease : .restoreRelease
        case let .changeRole(_, _, grant, _): return grant ? .grantRole : .revokeRole
        }
    }

    var subjectID: UUID? {
        switch self {
        case .invite, .exportAudit: return nil
        case let .approveSupplyChainException(input, _): return input.candidateID
        case let .activateTrustedPublisher(id, _, _), let .revokeSupplyChainException(id, _),
             let .cancelInvitation(id), let .closePaymentCancellation(id, _),
             let .releaseQuarantine(id, _, _), let .cancelPayment(id, _, _, _),
             let .changeRole(id, _, _, _): return id
        }
    }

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
        if let kind = fields["kind"], kind == "quarantineRelease" || kind == "restoreRelease",
           Set(fields.keys) == ["kind", "releaseID", "reason"],
           let rawID = fields["releaseID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID),
           let reason = fields["reason"], Self.validReason(reason) {
            self = .releaseQuarantine(releaseID: id, quarantined: kind == "quarantineRelease", reason: reason)
            return
        }
        if fields["kind"] == "closePaymentCancellation", Set(fields.keys) == ["kind", "operationID", "reason"],
           let rawID = fields["operationID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID),
           let reason = fields["reason"], Self.validReason(reason) {
            self = .closePaymentCancellation(operationID: id, reason: reason)
            return
        }
        if fields["kind"] == "cancelPayment", Set(fields.keys) == ["kind", "attemptID", "amount", "expectedBalance", "reason"],
           let rawID = fields["attemptID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID),
           let rawAmount = fields["amount"], let amount = Int(rawAmount), String(amount) == rawAmount,
           let rawBalance = fields["expectedBalance"], let balance = Int(rawBalance), String(balance) == rawBalance,
           amount > 0, amount <= balance, let reason = fields["reason"], Self.validReason(reason) {
            self = .cancelPayment(attemptID: id, amount: amount, expectedBalance: balance, reason: reason)
            return
        }
        if fields["kind"] == "activateTrustedPublisher", Set(fields.keys) == ["kind", "registrationID", "epoch", "reason"],
           let rawID = fields["registrationID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID),
           let rawEpoch = fields["epoch"], rawEpoch.utf8.count == 36, let epoch = UUID(uuidString: rawEpoch),
           let reason = fields["reason"], Self.validReason(reason) {
            self = .activateTrustedPublisher(registrationID: id, epoch: epoch, reason: reason)
            return
        }
        if fields["kind"] == "approveSupplyChainException",
           Set(fields.keys) == ["kind", "candidateID", "reportRevision", "source", "identifier", "expiresAtEpochSeconds", "reason"],
           let rawID = fields["candidateID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID),
           let rawRevision = fields["reportRevision"], rawRevision.utf8.count == 36, let revision = UUID(uuidString: rawRevision),
           let rawSource = fields["source"], let source = ReleaseSupplyChainPolicy.Source(rawValue: rawSource),
           let identifier = fields["identifier"], (1...256).contains(identifier.utf8.count),
           identifier.utf8.allSatisfy({ ($0 == 43 || $0 == 45 || $0 == 46) || (48...57).contains($0) || (65...90).contains($0) || $0 == 95 || (97...122).contains($0) }),
           let rawExpiry = fields["expiresAtEpochSeconds"], let expires = Int(rawExpiry), expires > 0, String(expires) == rawExpiry,
           let reason = fields["reason"], Self.validReason(reason) {
            self = .approveSupplyChainException(.init(candidateID: id, reportRevision: revision, source: source,
                identifier: identifier, expiresAtEpochSeconds: expires), reason: reason)
            return
        }
        if fields["kind"] == "revokeSupplyChainException", Set(fields.keys) == ["kind", "exceptionID", "reason"],
           let rawID = fields["exceptionID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID),
           let reason = fields["reason"], Self.validReason(reason) {
            self = .revokeSupplyChainException(exceptionID: id, reason: reason)
            return
        }
        if fields["kind"] == "exportAudit", Set(fields.keys) == ["kind", "reason"],
           let reason = fields["reason"], Self.validReason(reason) {
            self = .exportAudit(reason: reason)
            return
        }
        if let kind = fields["kind"], kind == "grantRole" || kind == "revokeRole",
           Set(fields.keys) == ["kind", "operatorID", "role", "reason"],
           let rawID = fields["operatorID"], rawID.utf8.count == 36, let id = UUID(uuidString: rawID),
           let rawRole = fields["role"], let role = OperatorRole(rawValue: rawRole),
           let reason = fields["reason"], Self.validReason(reason) {
            self = .changeRole(operatorID: id, role: role, grant: kind == "grantRole", reason: reason)
            return
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid operator action"))
    }

    private static func validReason(_ reason: String) -> Bool {
        !reason.isEmpty && reason.utf8.count <= 500 &&
            reason == reason.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !reason.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            !LogRedactor().containsCredentialMaterial(reason)
    }

    func encode(to encoder: any Encoder) throws {
        let fields: [String: String]
        switch self {
        case let .invite(email, role): fields = ["kind": "invite", "email": email, "role": role.rawValue]
        case let .releaseQuarantine(id, _, reason): fields = ["kind": key.rawValue, "releaseID": id.uuidString, "reason": reason]
        case let .closePaymentCancellation(id, reason):
            fields = ["kind": key.rawValue, "operationID": id.uuidString, "reason": reason]
        case let .cancelPayment(id, amount, balance, reason):
            fields = ["kind": key.rawValue, "attemptID": id.uuidString, "amount": String(amount), "expectedBalance": String(balance), "reason": reason]
        case let .activateTrustedPublisher(id, epoch, reason):
            fields = ["kind": key.rawValue, "registrationID": id.uuidString, "epoch": epoch.uuidString, "reason": reason]
        case let .approveSupplyChainException(input, reason):
            fields = ["kind": key.rawValue, "candidateID": input.candidateID.uuidString, "reportRevision": input.reportRevision.uuidString,
                      "source": input.source.rawValue, "identifier": input.identifier,
                      "expiresAtEpochSeconds": String(input.expiresAtEpochSeconds), "reason": reason]
        case let .revokeSupplyChainException(id, reason):
            fields = ["kind": key.rawValue, "exceptionID": id.uuidString, "reason": reason]
        case let .exportAudit(reason): fields = ["kind": "exportAudit", "reason": reason]
        case let .cancelInvitation(id): fields = ["kind": "cancelInvitation", "invitationID": id.uuidString]
        case let .changeRole(id, role, _, reason):
            fields = ["kind": key.rawValue, "operatorID": id.uuidString, "role": role.rawValue, "reason": reason]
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
