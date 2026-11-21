import Fluent
import Foundation
import RegistryCore
import SQLKit

struct OperatorActor: Codable, Sendable {
    let id: UUID
    let email: String
    let name: String
    let roles: [OperatorRole]
}

struct OperatorSessionStore {
    let database: any Database
    let relyingPartyID: String

    func resolve(tokenHash: String, now: Date = Date()) async throws -> OperatorActor? {
        try await database.transaction { tx in
            try await resolve(tokenHash: tokenHash, now: now, on: tx)
        }
    }

    /// Use the caller's transaction so authorization stays locked through the audited operation.
    func resolve(tokenHash: String, now: Date = Date(), on tx: any Database) async throws -> OperatorActor? {
        guard isOperatorTokenHash(tokenHash) else { return nil }
        guard let sql = tx as? any SQLDatabase else { throw Failure.sqlRequired }
        struct LockedSession: Decodable { let id: UUID; let operator_id: UUID }
        guard let locked = try await sql.raw("""
            SELECT id, operator_id FROM operator_sessions WHERE token_hash = \(bind: tokenHash)
            """).first(decoding: LockedSession.self) else { return nil }
        _ = try await sql.raw("SELECT id FROM operator_accounts WHERE id = \(bind: locked.operator_id) FOR UPDATE").all()
        _ = try await sql.raw("SELECT id FROM operator_sessions WHERE id = \(bind: locked.id) FOR UPDATE").all()
        guard let session = try await OperatorSession.find(locked.id, on: tx), session.$account.id == locked.operator_id,
              session.tokenHash == tokenHash, session.revokedAt == nil,
              session.authenticatedAt <= now, session.expiresAt > now, session.idleExpiresAt > now,
              let account = try await OperatorAccount.find(locked.operator_id, on: tx),
              account.state == .active, account.emailVerifiedAt != nil else { return nil }
        let grants = try await OperatorGrant.query(on: tx).filter(\.$account.$id == locked.operator_id)
            .filter(\.$revokedAt == nil).all()
        guard !grants.isEmpty,
              try await OperatorPasskey.query(on: tx).filter(\.$account.$id == locked.operator_id)
                .filter(\.$relyingPartyID == relyingPartyID).count() > 0 else { return nil }
        session.idleExpiresAt = min(session.expiresAt, now.addingTimeInterval(OperatorCookie.idleTTL))
        try await session.update(on: tx)
        return OperatorActor(id: locked.operator_id, email: account.email, name: account.name,
                             roles: grants.map(\.role).sorted { $0.rawValue < $1.rawValue })
    }

    func revoke(tokenHash: String) async throws {
        guard isOperatorTokenHash(tokenHash) else { return }
        try await OperatorSession.query(on: database).filter(\.$tokenHash == tokenHash).delete()
    }

    enum Failure: Error { case sqlRequired }
}
