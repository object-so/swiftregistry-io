import Fluent
import Foundation
import NIOCore
import RegistryCore
import SQLKit

enum AccountActionStoreError: Error, Equatable, Sendable {
    case invalidToken
    case invalidPassword
    case sqlRequired
}

struct AccountEmailVerificationStatus: Codable, Sendable, Equatable {
    let email: String
    let verifiedAt: Date?
}

struct FluentAccountActionStore: Sendable {
    let database: any Database

    func emailVerificationStatus(userID: UUID) async throws -> AccountEmailVerificationStatus? {
        guard let sql = database as? any SQLDatabase else { throw AccountActionStoreError.sqlRequired }
        return try await sql.raw("""
            SELECT u.email, v.verified_at AS "verifiedAt"
            FROM users AS u LEFT JOIN account_email_verifications AS v ON v.user_id = u.id AND v.email = u.email
            WHERE u.id = \(bind: userID)
            """).first(decoding: AccountEmailVerificationStatus.self)
    }

    func issue(userID: UUID, purpose: AccountActionPurpose, tokenHash: String, targetEmail: String, clock: @escaping @Sendable () -> Date = { Date() }) async throws {
        try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            guard user.email == targetEmail else { throw AccountActionStoreError.invalidToken }
            let now = clock()
            let token = try AccountActionToken(userID: userID, purpose: purpose, tokenHash: tokenHash,
                                               targetEmail: targetEmail, issuedAt: now,
                                               expiresAt: now.addingTimeInterval(purpose.maximumLifetime))
            try await AccountActionToken.query(on: tx)
                .filter(\.$user.$id == userID).filter(\.$purpose == purpose).filter(\.$consumedAt == nil)
                .set(\.$consumedAt, to: now).update()
            try await token.create(on: tx)
            // An anonymous reset request is not an action authenticated as the target user.
            try await AuditEvent(action: "auth.account_action.issued", subject: userID.uuidString,
                                 detail: purpose.rawValue, outcome: .requested).create(on: tx)
        }
    }

    func invalidateIssuedToken(tokenHash: String) async throws {
        guard Checksum.isSHA256Hex(tokenHash) else { throw AccountActionStoreError.invalidToken }
        guard let candidate = try await AccountActionToken.query(on: database).filter(\.$tokenHash == tokenHash).first() else { return }
        try await database.transaction { tx in
            do { _ = try await Self.lockUser(candidate.$user.id, on: tx) }
            catch AccountActionStoreError.invalidToken { return } // Deleted users have no remaining tokens (FK cascade).
            try await AccountActionToken.query(on: tx).filter(\.$tokenHash == tokenHash).filter(\.$consumedAt == nil)
                .set(\.$consumedAt, to: Date()).update()
        }
    }

    func resetPassword(tokenHash: String, password: String, passwordHasher: any PasswordHashing, clientIP: String? = nil, clock: @escaping @Sendable () -> Date = { Date() }) async throws -> UUID {
        let now = clock()
        guard PasswordPolicy.isAcceptable(password) else { throw AccountActionStoreError.invalidPassword }
        guard now.timeIntervalSince1970.isFinite, Checksum.isSHA256Hex(tokenHash),
              let candidate = try await AccountActionToken.query(on: database).filter(\.$tokenHash == tokenHash).first(),
              Self.canConsume(candidate, purpose: .passwordReset, now: now)
        else { throw AccountActionStoreError.invalidToken }
        let userID = candidate.$user.id
        let tokenID = try candidate.requireID()
        // Bcrypt runs outside the row lock; all authorization and token state are rechecked inside it.
        let passwordHash = try await passwordHasher.hash(password)
        return try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            guard let token = try await AccountActionToken.find(tokenID, on: tx) else { throw AccountActionStoreError.invalidToken }
            let now = clock()
            guard Self.canConsume(token, purpose: .passwordReset, now: now), token.targetEmail == user.email else { throw AccountActionStoreError.invalidToken }
            user.passwordHash = passwordHash
            try await user.update(on: tx)
            try await AccountActionToken.query(on: tx)
                .filter(\.$user.$id == userID).filter(\.$purpose == .passwordReset).filter(\.$consumedAt == nil)
                .set(\.$consumedAt, to: now).update()
            try await Session.query(on: tx).filter(\.$user.$id == userID).delete()
            try await SSOIdentity.query(on: tx).filter(\.$user.$id == userID).delete()
            try await SocialIdentity.query(on: tx).filter(\.$user.$id == userID).delete()
            try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID).delete()
            let event = try AuditEvent(actorID: userID, actorLabel: userID.uuidString,
                                       action: "auth.password.reset", subject: userID.uuidString, outcome: .success)
            event.ip = Self.auditIP(clientIP)
            try await event.create(on: tx)
            return userID
        }
    }

    func verifyEmail(tokenHash: String, clientIP: String? = nil, clock: @escaping @Sendable () -> Date = { Date() }) async throws -> UUID {
        guard Checksum.isSHA256Hex(tokenHash),
              let candidate = try await AccountActionToken.query(on: database).filter(\.$tokenHash == tokenHash).first(),
              Self.canConsume(candidate, purpose: .emailVerification, now: clock())
        else { throw AccountActionStoreError.invalidToken }
        let userID = candidate.$user.id
        let tokenID = try candidate.requireID()
        return try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            guard let token = try await AccountActionToken.find(tokenID, on: tx) else { throw AccountActionStoreError.invalidToken }
            let now = clock()
            guard Self.canConsume(token, purpose: .emailVerification, now: now), token.targetEmail == user.email
            else { throw AccountActionStoreError.invalidToken }
            if let proof = try await AccountEmailVerification.query(on: tx).filter(\.$user.$id == userID).first() {
                proof.email = user.email
                proof.verifiedAt = now
                try await proof.update(on: tx)
            } else {
                try await AccountEmailVerification(userID: userID, email: user.email, verifiedAt: now).create(on: tx)
            }
            try await AccountActionToken.query(on: tx)
                .filter(\.$user.$id == userID).filter(\.$purpose == .emailVerification).filter(\.$consumedAt == nil)
                .set(\.$consumedAt, to: now).update()
            let event = try AuditEvent(actorID: userID, actorLabel: userID.uuidString,
                                       action: "auth.email.verified", subject: userID.uuidString, outcome: .success)
            event.ip = Self.auditIP(clientIP)
            try await event.create(on: tx)
            return userID
        }
    }

    private static func auditIP(_ raw: String?) -> String? {
        guard let raw, raw.utf8.count <= 45,
              raw.allSatisfy({ $0.isASCII && ($0.isHexDigit || $0 == ":" || $0 == ".") }),
              (try? SocketAddress(ipAddress: raw, port: 0)) != nil else { return nil }
        return raw
    }

    private static func canConsume(_ token: AccountActionToken, purpose: AccountActionPurpose, now: Date) -> Bool {
        now.timeIntervalSince1970.isFinite && token.purpose == purpose && token.consumedAt == nil
            && token.issuedAt <= now && token.expiresAt > now
    }

    private static func lockUser(_ userID: UUID, on database: any Database) async throws -> User {
        guard let sql = database as? any SQLDatabase else { throw AccountActionStoreError.sqlRequired }
        let row = try await sql.raw("SELECT id FROM users WHERE id = \(bind: userID) FOR UPDATE").first()
        guard row != nil, let user = try await User.find(userID, on: database) else { throw AccountActionStoreError.invalidToken }
        return user
    }
}
