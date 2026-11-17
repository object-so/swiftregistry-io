import FluentKit
import Foundation

public enum OperatorAccountState: String, Codable, Sendable {
    case pending
    case active
    case suspended
}

public enum OperatorRole: String, Codable, CaseIterable, Sendable {
    case superadmin
    case `operator`
    case security
    case auditor
    case billing
    case support
}

/// Operator identity is independent of customer users, even when their email or UUID matches.
public final class OperatorAccount: Model, @unchecked Sendable {
    public static let schema = "operator_accounts"

    @ID(key: .id) public var id: UUID?
    @Field(key: "email") public var email: String
    @Field(key: "name") public var name: String
    @Field(key: "state") public var state: OperatorAccountState
    @OptionalField(key: "email_verified_at") public var emailVerifiedAt: Date?
    @Timestamp(key: "created_at", on: .create) public var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) public var updatedAt: Date?

    public init() {}

    public init(id: UUID? = nil, email: String, name: String) throws {
        let normalized = EmailNormalization.normalize(email)
        guard EmailNormalization.isValid(normalized),
              !normalized.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw OperatorAccountError.invalidEmail
        }
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayName.isEmpty, displayName.count <= 100,
              !displayName.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw OperatorAccountError.invalidName
        }
        self.id = id
        self.email = normalized
        self.name = displayName
        state = .pending
        emailVerifiedAt = nil
    }
}

public enum OperatorAccountError: Error, Equatable, Sendable {
    case invalidEmail
    case invalidName
}
