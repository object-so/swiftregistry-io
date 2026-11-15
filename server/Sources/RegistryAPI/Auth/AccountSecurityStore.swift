import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

/// Shared lock order: user -> credential/challenge. Organization authorization uses the existing owner lock.
struct AccountSecurityStore: Sendable {
    let database: any Database
    let tokens: TokenHasher

    static func lockUser(_ id: UUID, on tx: any Database) async throws -> User {
        guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
        guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: id) FOR UPDATE").first() != nil,
              let user = try await User.find(id, on: tx) else { throw Abort(.unauthorized) }
        return user
    }

    static func audit(_ action: String, user: User, on tx: any Database) async throws {
        try await AuditEvent(actorID: user.requireID(), actorLabel: user.email, action: action,
                             subject: user.email, outcome: .success).create(on: tx)
    }

    static func reauthenticate(_ user: User, currentPassword: String?, passwords: any PasswordHashing) async throws {
        guard let currentPassword, let hash = user.passwordHash,
              try await passwords.verify(currentPassword, against: hash) else { throw Abort(.unauthorized) }
    }

    static func deniedLogin(email: String, ip: String?, on database: any Database) async throws {
        let event = try AuditEvent(action: "auth.login.failed", subject: AuthController.loginAuditSubject(email),
                                   detail: "invalid credentials", outcome: .denied)
        event.ip = ip
        try await event.create(on: database)
    }

    func setup(userID: UUID, currentPassword: String?, passwords: any PasswordHashing) async throws -> String {
        try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            try await Self.reauthenticate(user, currentPassword: currentPassword, passwords: passwords)
            let existing = try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).first()
            guard existing?.confirmedAt == nil else { throw Abort(.conflict) }
            let secret = TOTP.newSecret()
            let row = existing ?? UserTOTP()
            row.$user.id = userID
            row.encryptedSecret = try tokens.sealTOTP(secret, userID: userID)
            row.lastUsedStep = nil
            try await row.save(on: tx)
            try await Self.audit("account.totp.setup", user: user, on: tx)
            var uri = URLComponents()
            uri.scheme = "otpauth"; uri.host = "totp"; uri.path = "/Swift Registry:" + user.email
            uri.queryItems = [URLQueryItem(name: "secret", value: TOTP.base32(secret)),
                              URLQueryItem(name: "issuer", value: "Swift Registry"),
                              URLQueryItem(name: "algorithm", value: "SHA1"),
                              URLQueryItem(name: "digits", value: "6"), URLQueryItem(name: "period", value: "30")]
            guard let value = uri.string else { throw Abort(.internalServerError) }
            return value
        }
    }

    func confirm(userID: UUID, code: String, currentPassword: String?, passwords: any PasswordHashing, now: Date = Date()) async throws -> [String] {
        try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            try await Self.reauthenticate(user, currentPassword: currentPassword, passwords: passwords)
            guard let row = try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).first(), row.confirmedAt == nil,
                  let step = TOTP.matchingStep(code: code, secret: try tokens.openTOTP(row.encryptedSecret, userID: userID), now: now, lastUsedStep: nil)
            else { throw Abort(.unauthorized) }
            row.confirmedAt = now; row.lastUsedStep = step
            try await row.update(on: tx)
            try await UserRecoveryCode.query(on: tx).filter(\.$user.$id == userID).delete()
            var codes: [String] = []
            for _ in 0..<10 {
                let generated = tokens.generate()
                let recovery = UserRecoveryCode()
                recovery.$user.id = userID; recovery.codeHash = generated.hash
                try await recovery.create(on: tx)
                codes.append(generated.plaintext)
            }
            // Existing sessions cannot remain a password-only bypass after enrollment.
            try await Session.query(on: tx).filter(\.$user.$id == userID).delete()
            try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID).delete()
            try await Self.audit("account.totp.enabled", user: user, on: tx)
            return codes
        }
    }

    func verifyCode(userID: UUID, code: String?, recoveryCode: String?, on tx: any Database, now: Date) async throws -> Bool {
        guard (code == nil) != (recoveryCode == nil),
              let row = try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).first(), row.confirmedAt != nil
        else { return false }
        if let recoveryCode {
            guard let recovery = try await UserRecoveryCode.query(on: tx).filter(\.$user.$id == userID)
                .filter(\.$codeHash == tokens.hash(recoveryCode)).filter(\.$usedAt == nil).first() else { return false }
            recovery.usedAt = now
            try await recovery.update(on: tx)
            return true
        }
        guard let code, let step = TOTP.matchingStep(code: code,
            secret: try tokens.openTOTP(row.encryptedSecret, userID: userID), now: now, lastUsedStep: row.lastUsedStep)
        else { return false }
        row.lastUsedStep = step
        try await row.update(on: tx)
        return true
    }

    /// Caller holds the user lock and commits false results so lockout counters survive denial.
    func verifyMFA(userID: UUID, code: String?, recoveryCode: String?, on tx: any Database, now: Date) async throws -> Bool {
        guard let row = try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).first(), row.confirmedAt != nil else { return false }
        if let until = row.lockedUntil {
            guard until <= now else { return false }
            row.failedAttempts = 0; row.lockedUntil = nil
        }
        let verified = try await verifyCode(userID: userID, code: code, recoveryCode: recoveryCode, on: tx, now: now)
        if verified {
            row.failedAttempts = 0; row.lockedUntil = nil
        } else {
            row.failedAttempts += 1
            if row.failedAttempts >= 5 { row.lockedUntil = now.addingTimeInterval(15 * 60) }
        }
        // verifyCode updates a separate model's lastUsedStep; only counter fields are dirty here.
        try await row.update(on: tx)
        return verified
    }

    func disable(userID: UUID, password: String, code: String, passwords: any PasswordHashing) async throws {
        let status: HTTPStatus = try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            func denied(_ status: HTTPStatus) async throws -> HTTPStatus {
                try await AccountActionProofStore.audit("account.totp.disable.denied", userID: userID, denied: true, on: tx)
                return status
            }
            guard let hash = user.passwordHash, try await passwords.verify(password, against: hash) else { return try await denied(.unauthorized) }
            // Enforced SSO owners must retain the factor required by their emergency login policy.
            do {
                guard !(try await SSOLoginPolicy.emergencyOwner(userID, on: tx)) else { return try await denied(.forbidden) }
            } catch let error as RegistryAbort where error.status == .forbidden { return try await denied(.forbidden) }
            guard try await verifyMFA(userID: userID, code: code, recoveryCode: nil, on: tx, now: Date()) else { return try await denied(.unauthorized) }
            try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).delete()
            try await UserRecoveryCode.query(on: tx).filter(\.$user.$id == userID).delete()
            try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID).delete()
            try await Self.audit("account.totp.disabled", user: user, on: tx)
            return .noContent
        }
        guard status == .noContent else { throw Abort(status) }
    }

    /// Password-verified callers receive either a pending token or a session, under the same user lock as enrollment.
    func passwordLogin(userID: UUID, expectedHash: String, session: NewSessionRecord) async throws -> PasswordLoginResult {
        try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            guard user.passwordHash == expectedHash else { throw SessionStoreError.credentialsChanged }
            let emergency = try await SSOLoginPolicy.emergencyOwner(userID, on: tx)
            let hasTOTP = try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).filter(\.$confirmedAt != nil).first() != nil
            guard !emergency || hasTOTP else { throw SSOLoginPolicy.denied() }
            if hasTOTP {
                return .pending(try await Self.pendingTOTP(user: user, social: false, tokens: tokens, on: tx))
            }
            return .session(try await Self.issue(session, user: user, on: tx))
        }
    }

    /// The caller already holds the user lock and has verified the first factor.
    static func pendingTOTP(user: User, social: Bool, tokens: TokenHasher, on tx: any Database) async throws -> String {
        let userID = try user.requireID(), generated = tokens.generate()
        try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID)
            .filter(\.$purpose ~~ ["totp", "social_totp"]).delete()
        let row = AuthenticationChallenge()
        row.$user.id = userID; row.tokenHash = generated.hash; row.bindingHash = generated.hash
        row.purpose = social ? "social_totp" : "totp"; row.passwordHash = user.passwordHash
        row.expiresAt = Date().addingTimeInterval(300); row.attempts = 0
        try await row.create(on: tx)
        return generated.plaintext
    }

    static func issue(_ session: NewSessionRecord, user: User, on tx: any Database) async throws -> AuthenticatedActor {
        let store = FluentSessionStore(database: tx)
        _ = try await store.create(session)
        guard let actor = try await store.resolveActor(tokenHash: session.tokenHash, now: Date()) else { throw Abort(.unauthorized) }
        try await Self.audit("auth.login.succeeded", user: user, on: tx)
        return actor
    }

    func finishPending(token: String, code: String?, recoveryCode: String?, sessionHash: String, ip: String? = nil, now: Date = Date()) async throws -> AuthenticatedActor? {
        guard let candidate = try await AuthenticationChallenge.query(on: database).filter(\.$tokenHash == tokens.hash(token)).first(),
              let userID = candidate.$user.id else {
            try await Self.deniedLogin(email: "", ip: ip, on: database)
            return nil
        }
        // Return nil on failure inside the transaction: throwing would roll back the attempt counter.
        return try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            func denied() async throws { try await Self.deniedLogin(email: user.email, ip: ip, on: tx) }
            guard let row = try await AuthenticationChallenge.find(candidate.id, on: tx), ["totp", "social_totp"].contains(row.purpose) else {
                try await denied(); return nil
            }
            guard row.expiresAt > now, row.attempts < 5, row.passwordHash == user.passwordHash else {
                try await row.delete(on: tx); try await denied(); return nil
            }
            guard try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).first() != nil else {
                try await denied(); return nil
            }
            let emergency = try await SSOLoginPolicy.emergencyOwner(userID, on: tx)
            guard row.purpose != "social_totp" || !emergency else {
                try await row.delete(on: tx); try await denied(); return nil
            }
            guard !emergency || (code != nil && recoveryCode == nil) else { try await denied(); return nil }
            guard try await verifyMFA(userID: userID, code: code, recoveryCode: recoveryCode, on: tx, now: now) else {
                try await denied()
                row.attempts += 1
                if row.attempts >= 5 { try await row.delete(on: tx) } else { try await row.update(on: tx) }
                return nil
            }
            try await row.delete(on: tx)
            if emergency { try await Self.audit("sso.owner.emergency", user: user, on: tx) }
            return try await Self.issue(.init(userID: userID, tokenHash: sessionHash, expiresAt: now.addingTimeInterval(SessionCookie.ttl)), user: user, on: tx)
        }
    }

    func changePassword(userID: UUID, current: String, new: String, keepSessionHash: String?, passwords: any PasswordHashing) async throws {
        guard PasswordPolicy.isAcceptable(new) else { throw Abort(.unprocessableEntity) }
        let newHash = try await passwords.hash(new)
        try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            guard let old = user.passwordHash, try await passwords.verify(current, against: old) else { throw Abort(.unauthorized) }
            user.passwordHash = newHash
            try await user.update(on: tx)
            let sessions = Session.query(on: tx).filter(\.$user.$id == userID)
            if let keepSessionHash { _ = sessions.filter(\.$tokenHash != keepSessionHash) }
            try await sessions.delete()
            try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID).delete()
            try await Self.audit("account.password.changed", user: user, on: tx)
        }
    }

    func deleteAccount(userID: UUID, password: String, passwords: any PasswordHashing) async throws {
        try await database.transaction { tx in
            let user = try await Self.lockUser(userID, on: tx)
            guard let hash = user.passwordHash, try await passwords.verify(password, against: hash) else { throw Abort(.unauthorized) }
            guard let sql = tx as? any SQLDatabase else { throw Abort(.serviceUnavailable) }
            // A member may concurrently be promoted to sole owner. Lock all memberships before discovering ownership.
            _ = try await sql.raw("SELECT id FROM memberships WHERE user_id = \(bind: userID) ORDER BY organization_id FOR UPDATE").all()
            let owned = try await Membership.query(on: tx).filter(\.$user.$id == userID).filter(\.$role == .owner).with(\.$organization).all()
            for membership in owned.sorted(by: { $0.$organization.id.uuidString < $1.$organization.id.uuidString }) {
                guard try await FluentOrgStore.authorizeOwnerLocked(tx, org: membership.$organization.id, caller: userID) > 1 else { throw Abort(.conflict, reason: "Transfer organization ownership first.") }
            }
            try await Self.audit("account.deleted", user: user, on: tx)
            try await user.delete(on: tx)
        }
    }
}

enum PasswordLoginResult: Sendable { case pending(String), session(AuthenticatedActor) }
