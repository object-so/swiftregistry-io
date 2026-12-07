import Crypto
import FluentKit
import Foundation
import SQLKit

public enum TrustedPublishingExchange {
    public enum Failure: Error, Equatable, Sendable {
        case expired, alreadyConsumed, sqlRequired
    }

    /// Issue only database-backed credentials in the supplied transaction.
    public static func consume<Value: Sendable>(_ identity: GitHubTrustedPublishing.Verified, on database: any Database,
                                               now: @escaping @Sendable () -> Date = { Date() },
                                               issue: @escaping @Sendable (any Database) async throws -> Value) async throws -> Value {
        let replayKey = Data(SHA256.hash(data: Data((GitHubTrustedPublishing.issuer + "\0" + identity.tokenID).utf8)))
        return try await database.transaction { transaction in
            guard identity.expiresAt > now() else { throw Failure.expired }
            guard let sql = transaction as? any SQLDatabase else { throw Failure.sqlRequired }
            let claimed = try await sql.raw("""
                INSERT INTO trusted_publishing_token_uses (token_hash, expires_at)
                VALUES (\(bind: replayKey), \(bind: identity.expiresAt))
                ON CONFLICT (token_hash) DO NOTHING RETURNING token_hash
                """).first()
            guard claimed != nil else { throw Failure.alreadyConsumed }
            guard identity.expiresAt > now() else { throw Failure.expired }
            let value = try await issue(transaction)
            guard identity.expiresAt > now() else { throw Failure.expired }
            return value
        }
    }
}
