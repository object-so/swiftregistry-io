import Fluent
import Foundation
import SQLKit
import RegistryCore

/// ``TokenManaging``의 운영 구현. 요청 DB에 바인딩되며 모든 질의를 **발급자 조직으로 스코프**한다(교차 테넌트
/// 격리). 평문은 절대 받지 않고(해시만), 폐기는 멱등이다.
struct FluentTokenStore: TokenManaging {
    let database: any Database
    let identity: PublishIdentity?
    let clientIP: String?

    init(database: any Database, identity: PublishIdentity?, clientIP: String? = nil) {
        self.database = database
        self.identity = identity
        self.clientIP = clientIP
    }

    func create(_ record: NewTokenRecord) async throws -> TokenSummary {
        guard let identity, identity.organizationID == record.organizationID else { throw TokenStoreError.organizationRequired }
        return try await database.transaction { tx in
            try await PublishJobs.lock(tx)
            try await Self.authorizeIssuer(identity, requested: record.scopes, on: tx)
            let token = try Token(organizationID: record.organizationID, name: record.name,
                                  tokenHash: record.tokenHash, scopes: record.scopes, expiresAt: record.expiresAt)
            do { try await token.create(on: tx) }
            catch {
                if Self.isUniqueViolation(error) { throw TokenStoreError.hashCollision }
                throw error
            }
            try await TokenPackagePolicy.store(record.packages, for: token, issuer: identity.packagePrincipal, on: tx)
            try await recordAudit(token, identity: identity, action: "token.issued",
                                  detail: "scopes=\(token.scopes.map(\.rawValue).joined(separator: ","))", on: tx)
            return try Self.summary(token, packages: record.packages)
        }
    }

    private static func authorizeIssuer(_ identity: PublishIdentity, requested: [TokenScope], on tx: any Database) async throws {
        guard tx.inTransaction, let sql = tx as? any SQLDatabase else { throw TokenStoreConfigurationError.transactionalSQLRequired }
        guard let org = identity.organizationID, let id = identity.tokenID,
              identity.serviceAccountID == nil, identity.serviceCredentialID == nil,
              Permission.tokenGrants(identity.scopes, .orgAdmin) else { throw TokenStoreError.notFound }
        try await authorizeLinkedOwner(identity, org: org, on: tx)
        try await sql.raw("SELECT id FROM tokens WHERE id = \(bind: id) AND organization_id = \(bind: org) FOR SHARE").run()
        guard let issuer = try await Token.query(on: tx).filter(\.$id == id).filter(\.$organization.$id == org).first(),
              issuer.$user.id == identity.userID, issuer.revokedAt == nil,
              issuer.expiresAt.map({ $0 > Date() }) ?? true,
              Permission.tokenGrants(issuer.scopes, .orgAdmin),
              requested.allSatisfy({ Permission.tokenGrants(identity.scopes, $0) && Permission.tokenGrants(issuer.scopes, $0) }) else {
            throw TokenStoreError.notFound
        }
    }

    private static func authorizeLinkedOwner(_ identity: PublishIdentity, org: UUID, on tx: any Database) async throws {
        guard let user = identity.userID else { return }
        guard identity.organizationID == org else { throw TokenStoreError.notFound }
        try await authorizeLinkedOwner(user: user, org: org, on: tx)
    }

    static func authorizeLinkedOwner(user: UUID, org: UUID, on tx: any Database) async throws {
        guard tx.inTransaction, let sql = tx as? any SQLDatabase else { throw TokenStoreConfigurationError.transactionalSQLRequired }
        guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: user) FOR KEY SHARE").first() != nil else {
            throw TokenStoreError.notFound
        }
        do { _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: user) }
        catch OrgStoreError.notFound { throw TokenStoreError.notFound }
    }

    func list(organizationID: UUID) async throws -> [TokenSummary] {
        guard let identity, identity.userID != nil else {
            return try await list(organizationID: organizationID, on: database)
        }
        return try await database.transaction { tx in
            try await Self.authorizeLinkedOwner(identity, org: organizationID, on: tx)
            return try await list(organizationID: organizationID, on: tx)
        }
    }

    private func list(organizationID: UUID, on database: any Database) async throws -> [TokenSummary] {
        let tokens = try await Token.query(on: database)
            .filter(\.$organization.$id == organizationID)
            .sort(\.$createdAt, .descending)
            .all()
        let caps = try await TokenPackagePolicy.list(tokenIDs: tokens.map { try $0.requireID() }, org: organizationID, on: database)
        return try tokens.map { try Self.summary($0, packages: caps[$0.requireID()] ?? []) }
    }

    func revoke(id: UUID, organizationID: UUID) async throws {
        guard let identity, identity.organizationID == organizationID else { throw TokenStoreError.notFound }
        try await database.transaction { tx in
            // Same queue -> token lock order as the worker's final persistence transaction.
            try await PublishJobs.lock(tx)
            try await Self.authorizeLinkedOwner(identity, org: organizationID, on: tx)
            guard let token = try await Self.lockedToken(id: id, organizationID: organizationID, on: tx)
            else { throw TokenStoreError.notFound }
            try await PublishJobs.cancelQueued(tokenID: id, organizationID: organizationID, on: tx)
            guard token.revokedAt == nil else { return }
            token.revokedAt = Date()
            try await token.update(on: tx)
            try await recordAudit(token, identity: identity, action: "token.revoked", on: tx)
        }
    }

    /// Both revocation paths lock before reading the state, so a waiter observes the committed revocation.
    static func lockedToken(id: UUID, organizationID: UUID, on db: any Database) async throws -> Token? {
        guard db.inTransaction, let sql = db as? any SQLDatabase else { throw TokenStoreConfigurationError.transactionalSQLRequired }
        try await sql.raw("""
            SELECT id FROM tokens
            WHERE id = \(bind: id) AND organization_id = \(bind: organizationID)
            FOR UPDATE
            """).run()
        return try await Token.query(on: db)
            .filter(\.$id == id).filter(\.$organization.$id == organizationID).first()
    }

    private func recordAudit(_ token: Token, identity: PublishIdentity, action: String,
                             detail: String? = nil, on tx: any Database) async throws {
        guard let orgID = identity.organizationID,
              let org = try await Organization.find(orgID, on: tx) else { throw TokenStoreError.organizationRequired }
        let label = identity.actorLabel.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            ?? identity.tokenID?.uuidString ?? "bearer-token"
        try await FluentAuditLog(database: tx).persist(AuditRecord(
            action: action, subject: try token.requireID().uuidString, detail: detail,
            organizationID: orgID, organizationLabel: org.slug,
            actorUserID: identity.userID, actorLabel: label, ip: clientIP, outcome: .success))
    }

    private static func summary(_ token: Token, packages: [TokenPackageCapability] = []) throws -> TokenSummary {
        TokenSummary(
            id: try token.requireID(),
            name: token.name,
            scopes: token.scopes,
            lastUsedAt: token.lastUsedAt,
            lastUsedIP: token.lastUsedIP,
            expiresAt: token.expiresAt,
            revokedAt: token.revokedAt,
            createdAt: token.createdAt,
            packages: packages
        )
    }

    /// Postgres UNIQUE 위반(23505) 탐지. 드라이버 오류 표현이 버전마다 달라 문자열로 보수적으로 매칭한다
    /// (``FluentPublishStore``와 동일 — 향후 공용 헬퍼로 호이스트 대상).
    static func isUniqueViolation(_ error: any Error) -> Bool {
        let text = String(reflecting: error).lowercased()
        return text.contains("23505") || text.contains("duplicate key") || text.contains("unique constraint")
    }
}

enum TokenStoreConfigurationError: Error, Equatable { case transactionalSQLRequired }
