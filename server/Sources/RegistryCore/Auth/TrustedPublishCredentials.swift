import FluentKit
import Foundation
import SQLKit

public struct TrustedPublishCredentials: Sendable {
    public enum Failure: Error, Sendable { case invalidCredential, sqlRequired }

    public struct Issued: Sendable {
        public let plaintext: String
        public let expiresAt: Date
    }

    public struct Authorized: Sendable {
        public let id: UUID
        public let organizationID: UUID
        public let packageID: UUID
    }

    private struct Registration {
        let organization: UUID
        let package: UUID
        let policyJSON: String
        let epoch: UUID
    }

    let database: any Database
    let tokens: TokenHasher

    public init(database: any Database, tokens: TokenHasher) {
        self.database = database
        self.tokens = tokens
    }

    private func registration(_ id: UUID, scope: Scope, name: PackageName, on database: any Database) async throws -> Registration {
        guard let sql = database as? any SQLDatabase else { throw Failure.sqlRequired }
        guard let row = try await sql.raw("""
            SELECT r.organization_id, r.package_id, r.policy_json, r.epoch
            FROM trusted_publisher_registrations r
            JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id AND s.organization_id = r.organization_id
            WHERE r.id = \(bind: id) AND r.disabled_at IS NULL AND r.revoked_at IS NULL AND s.name = \(bind: scope.value) AND p.name = \(bind: name.value)
            FOR SHARE OF r, p, s
            """).first() else { throw Failure.invalidCredential }
        return try Registration(organization: row.decode(column: "organization_id", as: UUID.self),
            package: row.decode(column: "package_id", as: UUID.self),
            policyJSON: row.decode(column: "policy_json", as: String.self), epoch: row.decode(column: "epoch", as: UUID.self))
    }

    public func issue(registration id: UUID, jwt: String, scope: Scope, name: PackageName, version: SemanticVersion,
                      now: @escaping @Sendable () -> Date = { Date() },
                      loadKeys: @Sendable (String) async throws -> [OIDCJWK]) async throws -> Issued {
        let registered = try await registration(id, scope: scope, name: name, on: database)
        let policy = try JSONDecoder().decode(GitHubTrustedPublishing.self, from: Data(registered.policyJSON.utf8))
        let keys = try await loadKeys(GitHubTrustedPublishing.signingKeyID(jwt))
        let at = now()
        let verified = try policy.verify(jwt, keys: keys, now: at, oldestIssuedAt: at.addingTimeInterval(-300))
        return try await TrustedPublishingExchange.consume(verified, on: database, now: now) { transaction in
            guard let sql = transaction as? any SQLDatabase else { throw Failure.sqlRequired }
            let latest = try await registration(id, scope: scope, name: name, on: transaction)
            guard latest.organization == registered.organization, latest.package == registered.package,
                  latest.epoch == registered.epoch else { throw Failure.invalidCredential }
            let expires = min(verified.expiresAt, now().addingTimeInterval(300))
            let token = tokens.generateTrustedPublishCredential()
            try await sql.raw("""
                INSERT INTO trusted_publish_credentials
                    (id, registration_id, organization_id, package_id, registration_epoch, scope, name, version, token_hash, expires_at)
                VALUES (\(bind: UUID()), \(bind: id), \(bind: registered.organization), \(bind: registered.package),
                        \(bind: registered.epoch), \(bind: scope.value), \(bind: name.value),
                        \(bind: version.precedenceDescription), \(bind: token.hash), \(bind: expires))
                """).run()
            return Issued(plaintext: token.plaintext, expiresAt: expires)
        }
    }

    /// Use the publication transaction's database when checking permission immediately before committing.
    public func authorize(_ plaintext: String, scope: Scope, name: PackageName, version: SemanticVersion,
                          now: @Sendable () -> Date = { Date() }) async throws -> Authorized {
        let identity = try await authenticate(plaintext, now: now)
        return try await Self.authorize(identity.id, scope: scope, name: name, version: version, on: database, now: now)
    }

    public func authenticate(_ plaintext: String, now: @Sendable () -> Date = { Date() }) async throws -> Authorized {
        let prefix = TokenHasher.trustedPublishCredentialPrefix
        guard plaintext.hasPrefix(prefix), plaintext.utf8.count == prefix.utf8.count + 43 else { throw Failure.invalidCredential }
        guard let sql = database as? any SQLDatabase else { throw Failure.sqlRequired }
        guard let row = try await sql.raw("""
            SELECT c.id, c.organization_id, c.package_id, c.expires_at
            FROM trusted_publish_credentials c
            JOIN trusted_publisher_registrations r ON r.id = c.registration_id AND r.epoch = c.registration_epoch
              AND r.organization_id = c.organization_id AND r.package_id = c.package_id
            JOIN packages p ON p.id = c.package_id AND p.name = c.name
            JOIN scopes s ON s.id = p.scope_id AND s.name = c.scope AND s.organization_id = c.organization_id
            WHERE c.token_hash = \(bind: tokens.hash(plaintext)) AND r.disabled_at IS NULL AND r.revoked_at IS NULL AND c.expires_at > \(bind: now())
            """).first(), try row.decode(column: "expires_at", as: Date.self) > now() else { throw Failure.invalidCredential }
        return try Self.authorization(row)
    }

    /// Recheck after resolving a bearer or restoring its scoped identity from an authorized publication job.
    public static func authorize(_ credentialID: UUID, scope: Scope, name: PackageName, version: SemanticVersion,
                                 on database: any Database, now: @Sendable () -> Date = { Date() }) async throws -> Authorized {
        guard let sql = database as? any SQLDatabase else { throw Failure.sqlRequired }
        guard let row = try await sql.raw("""
            SELECT c.id, c.organization_id, c.package_id, c.expires_at
            FROM trusted_publish_credentials c
            JOIN trusted_publisher_registrations r ON r.id = c.registration_id
               AND r.organization_id = c.organization_id AND r.package_id = c.package_id AND r.epoch = c.registration_epoch
            JOIN packages p ON p.id = c.package_id
            JOIN scopes s ON s.id = p.scope_id AND s.organization_id = c.organization_id
            WHERE c.id = \(bind: credentialID) AND r.disabled_at IS NULL AND r.revoked_at IS NULL
              AND c.expires_at > \(bind: now()) AND c.scope = \(bind: scope.value) AND s.name = c.scope
              AND c.name = \(bind: name.value) AND p.name = c.name
              AND c.version = \(bind: version.precedenceDescription)
            FOR SHARE OF c, r, p, s
            """).first(), try row.decode(column: "expires_at", as: Date.self) > now() else { throw Failure.invalidCredential }
        return try authorization(row)
    }

    private static func authorization(_ row: any SQLRow) throws -> Authorized {
        try Authorized(id: row.decode(column: "id", as: UUID.self),
            organizationID: row.decode(column: "organization_id", as: UUID.self), packageID: row.decode(column: "package_id", as: UUID.self))
    }
}
