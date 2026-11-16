import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

struct AccountActionBinding: Sendable {
    let intentID: UUID
    let action: AccountCredentialAction
    let sessionHash: String
    let bindingHash: String
    let origin: String
    let locale: String
}

struct AccountCredentialPolicy: Sendable {
    let relyingPartyID: String?
    let socialRevisions: [SocialLoginProvider: String]
}

struct AccountActionProofStore: Sendable {
    let database: any Database
    let tokens: TokenHasher
    let policy: AccountCredentialPolicy

    enum Failure: Error, Equatable, Sendable { case invalidProof, lastCredential, policyDenied }
    struct Completion<Value: Sendable>: Sendable {
        let value: Value
        let actor: AuthenticatedActor
    }

    static func passwordRevision(_ hash: String, tokens: TokenHasher) -> String {
        tokens.hash("account-password:\(hash)")
    }
    static func passkeyRevision(_ key: UserPasskey, tokens: TokenHasher) -> String {
        tokens.hash("account-passkey:\(key.credentialID):\(key.publicKey.base64EncodedString())")
    }
    static func socialRevision(_ identity: SocialIdentity, tokens: TokenHasher) -> String {
        tokens.hash("account-social:\(identity.provider.rawValue):\(identity.issuer):\(identity.subject)")
    }
    static func ssoRevision(_ identity: SSOIdentity, tokens: TokenHasher) -> String {
        tokens.hash("account-sso:\(identity.$organization.id):\(identity.$user.id):\(identity.issuer):\(identity.subject)")
    }

    static func audit(_ action: String, userID: UUID, denied: Bool = false, on db: any Database) async throws {
        try await AuditEvent(actorID: userID, actorLabel: userID.uuidString, action: action,
            subject: userID.uuidString, outcome: denied ? .denied : .success).create(on: db)
    }

    func currentSessionExpiry(userID: UUID, hash: String, on tx: any Database, clock: @Sendable () -> Date) async throws -> Date? {
        guard Checksum.isSHA256Hex(hash), let sql = tx as? any SQLDatabase else { return nil }
        try await sql.raw("SELECT id FROM sessions WHERE user_id = \(bind: userID) AND token_hash = \(bind: hash) FOR UPDATE").run()
        guard let row = try await Session.query(on: tx).filter(\.$user.$id == userID).filter(\.$tokenHash == hash).first()
        else { return nil }
        guard row.revokedAt == nil, row.expiresAt > clock() else { return nil }
        return row.expiresAt
    }

    func sourceIsUsable(_ source: AccountCredentialSource, user: User, on tx: any Database, now: Date) async throws -> Bool {
        let userID = try user.requireID(), emergency: Bool
        if case .sso = source { emergency = false }
        else {
            do { emergency = try await SSOLoginPolicy.emergencyOwner(userID, on: tx) }
            catch let error as RegistryAbort where error.status == .forbidden { return false }
        }
        switch source {
        case let .password(revision):
            guard let hash = user.passwordHash, TokenHasher.constantTimeEquals(revision, Self.passwordRevision(hash, tokens: tokens)) else { return false }
            let factor = try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).first()
            guard !emergency || factor?.confirmedAt != nil else { return false }
            if let factor, factor.confirmedAt != nil, let until = factor.lockedUntil { return until <= now }
            return true
        case let .passkey(id, relyingPartyID, revision):
            guard !emergency, policy.relyingPartyID == relyingPartyID,
                  let row = try await UserPasskey.find(id, on: tx), row.$user.id == userID, row.relyingPartyID == relyingPartyID else { return false }
            return TokenHasher.constantTimeEquals(revision, Self.passkeyRevision(row, tokens: tokens))
        case let .social(id, provider, revision, configurationRevision):
            guard !emergency, policy.socialRevisions[provider] == configurationRevision,
                  let row = try await SocialIdentity.find(id, on: tx), row.$user.id == userID,
                  row.provider == provider, row.issuer == provider.issuer else { return false }
            return TokenHasher.constantTimeEquals(revision, Self.socialRevision(row, tokens: tokens))
        case let .sso(id, org, revision, configurationRevision):
            guard let identity = try await SSOIdentity.find(id, on: tx), identity.$user.id == userID, identity.$organization.id == org,
                  TokenHasher.constantTimeEquals(revision, Self.ssoRevision(identity, tokens: tokens)),
                  let config = try await OrganizationSSO.query(on: tx).filter(\.$organization.$id == org).first(), config.enabled,
                  config.revision == configurationRevision, ["oidc", "saml"].contains(config.protocolName),
                  TokenHasher.constantTimeEquals(identity.issuer, config.issuer),
                  try await Membership.query(on: tx).filter(\.$organization.$id == org).filter(\.$user.$id == userID).first() != nil else { return false }
            do { try await SSOController.entitlement(org, on: tx, path: "/api/account/reauth", now: now) }
            catch let error as RegistryAbort where error.status == .forbidden { return false }
            let otherOrgs = try await Membership.query(on: tx).filter(\.$user.$id == userID).filter(\.$organization.$id != org).all().map { $0.$organization.id }
            if otherOrgs.isEmpty { return true }
            return try await OrganizationSSO.query(on: tx).filter(\.$organization.$id ~~ otherOrgs)
                .filter(\.$enabled == true).filter(\.$enforced == true).count() == 0
        }
    }

    private func lockConfiguration(for source: AccountCredentialSource, on tx: any Database) async throws {
        if case let .sso(_, org, _, _) = source {
            try await PublishJobs.sql(tx).raw("SELECT id FROM organization_sso WHERE organization_id = \(bind: org) FOR SHARE").run()
        }
    }

    private func lockIdentity(for source: AccountCredentialSource, on tx: any Database) async throws {
        if case let .sso(id, _, _, _) = source {
            try await PublishJobs.sql(tx).raw("SELECT id FROM sso_identities WHERE id = \(bind: id) FOR SHARE").run()
        }
    }

    private func lockProofConfiguration(token: String, userID: UUID, binding: AccountActionBinding, on tx: any Database, now: Date) async throws {
        guard let row = try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID).filter(\.$tokenHash == tokens.hash(token))
            .filter(\.$purpose == AccountChallengePurpose.proof.rawValue).first(), let encrypted = row.context,
              let context = try? AccountActionContext.open(encrypted, tokens: tokens, challengeID: row.requireID(), userID: userID,
                intentID: binding.intentID, action: binding.action, sessionHash: binding.sessionHash, bindingHash: binding.bindingHash,
                origin: binding.origin, now: now) else { return }
        try await lockConfiguration(for: context.source, on: tx)
    }

    func passwordProof(userID: UUID, binding: AccountActionBinding, currentPassword: String,
                       code: String?, recoveryCode: String?, passwords: any PasswordHashing,
                       clock: @escaping @Sendable () -> Date = { Date() }) async throws -> String? {
        guard currentPassword.utf8.count <= 4096, let candidate = try await User.find(userID, on: database),
              let expected = candidate.passwordHash, try await passwords.verify(currentPassword, against: expected) else {
            try await Self.audit("account.reauthentication.failed", userID: userID, denied: true, on: database)
            return nil
        }
        let verifiedAt = clock()
        return try await database.transaction { tx in
            let user = try await AccountSecurityStore.lockUser(userID, on: tx)
            let source = AccountCredentialSource.password(revision: Self.passwordRevision(expected, tokens: tokens))
            guard try await currentSessionExpiry(userID: userID, hash: binding.sessionHash, on: tx, clock: clock) != nil,
                  try await sourceIsUsable(source, user: user, on: tx, now: clock()) else {
                try await Self.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
                return nil
            }
            let factor = try await UserTOTP.query(on: tx).filter(\.$user.$id == userID).filter(\.$confirmedAt != nil).first()
            if factor != nil {
                let emergency = try await SSOLoginPolicy.emergencyOwner(userID, on: tx)
                guard !emergency || (code != nil && recoveryCode == nil),
                      try await AccountSecurityStore(database: tx, tokens: tokens).verifyMFA(userID: userID,
                        code: code, recoveryCode: recoveryCode, on: tx, now: clock()) else {
                    try await Self.audit("account.reauthentication.failed", userID: userID, denied: true, on: tx)
                    return nil
                }
            }
            return try await issueVerified(source: source, userID: userID, binding: binding, verifiedAt: verifiedAt, on: tx, clock: clock)
        }
    }

    /// Called only after fresh credential verification, in the transaction updating its counters.
    func issueVerified(source: AccountCredentialSource, userID: UUID, binding: AccountActionBinding,
                       verifiedAt: Date, on tx: any Database, clock: @Sendable () -> Date = { Date() }) async throws -> String {
        try await lockConfiguration(for: source, on: tx)
        let user = try await AccountSecurityStore.lockUser(userID, on: tx)
        try await lockIdentity(for: source, on: tx)
        guard verifiedAt.timeIntervalSince1970.isFinite, (0...253_402_300_499).contains(verifiedAt.timeIntervalSince1970),
              try await currentSessionExpiry(userID: userID, hash: binding.sessionHash, on: tx, clock: clock) != nil,
              try await sourceIsUsable(source, user: user, on: tx, now: clock()) else { throw Failure.invalidProof }
        let issued = Int64(verifiedAt.timeIntervalSince1970.rounded(.down)), id = UUID(), token = tokens.generate()
        let context = AccountActionContext(version: 1, intentID: binding.intentID, action: binding.action, source: source,
            sessionHash: binding.sessionHash, bindingHash: binding.bindingHash, origin: binding.origin, locale: binding.locale,
            issuedAt: issued, expiresAt: issued + 300)
        let row = AuthenticationChallenge()
        row.id = id; row.$user.id = userID; row.tokenHash = token.hash; row.bindingHash = binding.bindingHash
        row.purpose = AccountChallengePurpose.proof.rawValue; row.expiresAt = Date(timeIntervalSince1970: Double(context.expiresAt)); row.attempts = 0
        row.context = try context.seal(tokens: tokens, challengeID: id, userID: userID, now: clock())
        try await row.create(on: tx)
        try await Self.audit("account.reauthentication.succeeded", userID: userID, on: tx)
        return token.plaintext
    }

    private func removesSource(_ action: AccountCredentialAction, source: AccountCredentialSource) -> Bool {
        switch (action, source) {
        case (.removePassword, .password(_)): return true
        case let (.removePasskey(target), .passkey(id, _, _)): return target == id
        case let (.unlink(target), .social(id, _, _, _)): return target == id
        default: return false
        }
    }

    private func targetIsOwned(_ action: AccountCredentialAction, user: User, on tx: any Database) async throws -> Bool {
        let userID = try user.requireID()
        switch action {
        case let .unlink(id): return try await SocialIdentity.find(id, on: tx)?.$user.id == userID
        case let .removePasskey(id): return try await UserPasskey.find(id, on: tx)?.$user.id == userID
        case .removePassword: return user.passwordHash != nil
        case let .link(provider): return policy.socialRevisions[provider] != nil
        case .registerPasskey: return policy.relyingPartyID != nil
        default: return true
        }
    }

    /// Read under the user lock; a pending provider check must not consume a proof before its callback.
    func proofContext(token: String, userID: UUID, binding: AccountActionBinding, on tx: any Database,
                      clock: @Sendable () -> Date) async throws -> (row: AuthenticationChallenge, context: AccountActionContext) {
        guard (1...256).contains(token.utf8.count),
              try await currentSessionExpiry(userID: userID, hash: binding.sessionHash, on: tx, clock: clock) != nil,
              let row = try await AuthenticationChallenge.query(on: tx).filter(\.$tokenHash == tokens.hash(token)).first(),
              row.$user.id == userID, row.purpose == AccountChallengePurpose.proof.rawValue, row.attempts == 0,
              TokenHasher.constantTimeEquals(row.bindingHash, binding.bindingHash), let encrypted = row.context else { throw Failure.invalidProof }
        let context: AccountActionContext
        do {
            context = try AccountActionContext.open(encrypted, tokens: tokens, challengeID: row.requireID(), userID: userID,
                intentID: binding.intentID, action: binding.action, sessionHash: binding.sessionHash, bindingHash: binding.bindingHash,
                origin: binding.origin, now: clock())
        } catch { throw Failure.invalidProof }
        return (row, context)
    }

    /// Credential mutation, proof retirement, session rotation and audit either all commit or all roll back.
    func withProof<Value: Sendable>(token: String, userID: UUID, binding: AccountActionBinding, newSessionHash: String,
                                   clock: @escaping @Sendable () -> Date = { Date() },
                                   mutate: @escaping @Sendable (User, any Database) async throws -> Value) async throws -> Completion<Value> {
        guard (1...256).contains(token.utf8.count), Checksum.isSHA256Hex(newSessionHash),
              newSessionHash != binding.sessionHash else { throw Failure.invalidProof }
        let result: Result<Completion<Value>, Failure>
        do {
            result = try await database.transaction { tx in
                // SSO writers take configuration first; recovery continues to take user before identity.
                try await lockProofConfiguration(token: token, userID: userID, binding: binding, on: tx, now: clock())
                let user = try await AccountSecurityStore.lockUser(userID, on: tx)
                func denied(_ failure: Failure, retire: AuthenticationChallenge? = nil) async throws -> Result<Completion<Value>, Failure> {
                    if let retire { try await retire.delete(on: tx) }
                    try await Self.audit("account.credential.change.denied", userID: userID, denied: true, on: tx)
                    return .failure(failure)
                }
                let checked: (row: AuthenticationChallenge, context: AccountActionContext)
                do {
                    checked = try await proofContext(token: token, userID: userID, binding: binding, on: tx, clock: clock)
                } catch let failure as Failure { return try await denied(failure) }
                let (row, context) = checked
                try await lockIdentity(for: context.source, on: tx)
                guard row.expiresAt.timeIntervalSince1970 == Double(context.expiresAt), row.expiresAt > clock(),
                      try await sourceIsUsable(context.source, user: user, on: tx, now: clock()),
                      try await targetIsOwned(binding.action, user: user, on: tx) else { return try await denied(.invalidProof, retire: row) }
                if binding.action == .removePassword, try await SSOEmergencyPolicy.requiresEmergencyMethods(userID, on: tx) {
                    return try await denied(.policyDenied, retire: row)
                }
                // A freshly proved, still-usable different credential guarantees one remaining method under the user lock.
                guard !removesSource(binding.action, source: context.source) else { return try await denied(.lastCredential, retire: row) }
                let value = try await mutate(user, tx)
                guard row.expiresAt > clock(),
                      let sourceSessionExpiry = try await currentSessionExpiry(userID: userID, hash: binding.sessionHash, on: tx, clock: clock) else { throw Failure.invalidProof }
                try await AuthenticationChallenge.query(on: tx).filter(\.$user.$id == userID).delete()
                try await Session.query(on: tx).filter(\.$user.$id == userID).delete()
                let sessions = FluentSessionStore(database: tx)
                _ = try await sessions.create(.init(userID: userID, tokenHash: newSessionHash, expiresAt: clock().addingTimeInterval(SessionCookie.ttl)))
                guard let actor = try await sessions.resolveActor(tokenHash: newSessionHash, now: clock()) else { throw Failure.invalidProof }
                try await AuditEvent(actorID: userID, actorLabel: userID.uuidString, action: binding.action.auditAction,
                    subject: binding.action.auditSubject(userID: userID, intentID: binding.intentID), outcome: .success).create(on: tx)
                guard min(row.expiresAt, sourceSessionExpiry) > clock() else { throw Failure.invalidProof }
                if case .sso = context.source, !(try await sourceIsUsable(context.source, user: user, on: tx, now: clock())) { throw Failure.invalidProof }
                return .success(Completion(value: value, actor: actor))
            }
        } catch {
            // A failed mutation must roll back before its separate denial audit is persisted.
            try await Self.audit("account.credential.change.failed", userID: userID, denied: true, on: database)
            throw error
        }
        return try result.get()
    }
}
