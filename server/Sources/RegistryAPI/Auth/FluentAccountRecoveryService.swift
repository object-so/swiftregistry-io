import Foundation
import RegistryCore

enum AccountRecoveryAdmission: Sendable, Equatable {
    case passwordReset(email: String)
    case emailVerification(userID: UUID)
}

/// Persistence adapter; constructing this does not install or activate a mail service.
struct FluentAccountRecoveryService: AccountRecoveryServing {
    let actions: FluentAccountActionStore
    let tokens: TokenHasher
    let passwords: any PasswordHashing
    let admit: @Sendable (AccountRecoveryAdmission) throws -> Void

    func requestPasswordReset(email: String) throws {
        try admit(.passwordReset(email: email))
    }

    func requestEmailVerification(userID: UUID) throws {
        try admit(.emailVerification(userID: userID))
    }

    func resetPassword(token: String, newPassword: String, clientIP: String?) async throws {
        _ = try await actions.resetPassword(tokenHash: tokens.hash(token), password: newPassword, passwordHasher: passwords, clientIP: clientIP)
    }

    func verifyEmail(token: String, clientIP: String?) async throws {
        _ = try await actions.verifyEmail(tokenHash: tokens.hash(token), clientIP: clientIP)
    }

    func emailVerificationStatus(userID: UUID) async throws -> AccountEmailVerificationStatus? {
        try await actions.emailVerificationStatus(userID: userID)
    }
}
