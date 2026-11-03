import Fluent
import Foundation
import RegistryCore
import SQLKit

/// ``SessionManaging``의 운영 구현. 요청 DB에 바인딩되며 평문은 절대 받지 않고(해시만), 폐기는 멱등이다.
struct FluentSessionStore: SessionManaging {
    let database: any Database
    var clientIP: String? = nil

    func create(_ record: NewSessionRecord) async throws -> StoredSession {
        let session = try Session(userID: record.userID, tokenHash: record.tokenHash, expiresAt: record.expiresAt)
        do {
            try await session.create(on: database)
        } catch {
            // token_hash UNIQUE 위반(해시 충돌은 사실상 불가능) → 누설 없는 일반 충돌로 매핑.
            if FluentTokenStore.isUniqueViolation(error) { throw SessionStoreError.hashCollision }
            throw error
        }
        return StoredSession(id: try session.requireID(), userID: record.userID, expiresAt: record.expiresAt)
    }

    func createForLogin(_ record: NewSessionRecord, expectedPasswordHash: String) async throws -> AuthenticatedActor {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw SessionStoreError.actorUnavailable }
            struct CredentialRow: Decodable { let password_hash: String? }
            let row = try await sql.raw("""
                SELECT password_hash FROM users WHERE id = \(bind: record.userID) FOR UPDATE
                """).first(decoding: CredentialRow.self)
            guard !expectedPasswordHash.isEmpty, row?.password_hash == expectedPasswordHash else {
                throw SessionStoreError.credentialsChanged
            }
            let emergency = try await SSOLoginPolicy.emergencyOwner(record.userID, on: tx)
            guard !emergency else { throw SessionStoreError.secondFactorRequired }
            guard try await UserTOTP.query(on: tx).filter(\.$user.$id == record.userID)
                .filter(\.$confirmedAt != nil).first() == nil else { throw SessionStoreError.secondFactorRequired }
            let store = FluentSessionStore(database: tx, clientIP: clientIP)
            _ = try await store.create(record)
            guard let actor = try await store.resolveActor(tokenHash: record.tokenHash, now: Date()) else {
                throw SessionStoreError.actorUnavailable
            }
            let event = try AuditEvent(actorID: actor.userID, actorLabel: actor.email,
                                       action: "auth.login.succeeded", subject: AuthController.loginAuditSubject(actor.email), outcome: .success)
            event.ip = clientIP
            try await event.create(on: tx)
            return actor
        }
    }

    func resolveActor(tokenHash: String, now: Date) async throws -> AuthenticatedActor? {
        guard let session = try await Session.query(on: database)
            .filter(\.$tokenHash == tokenHash)
            .filter(\.$revokedAt == nil)
            .first()
        else { return nil }
        // 만료된 세션은 인증 거부(행은 reaper가 정리 — #후속).
        guard session.expiresAt > now else { return nil }

        let user = try await session.$user.get(on: database)
        let memberships = try await Membership.query(on: database)
            .filter(\.$user.$id == session.$user.id)
            .with(\.$organization)
            .all()
        let actorMemberships = try memberships.map { membership in
            ActorMembership(
                organizationID: try membership.organization.requireID(),
                slug: membership.organization.slug,
                name: membership.organization.name,
                role: membership.role
            )
        }
        return AuthenticatedActor(
            userID: try user.requireID(),
            email: user.email,
            name: user.name,
            memberships: actorMemberships
        )
    }

    func revoke(tokenHash: String) async throws {
        // 멱등 하드 삭제 — 일치 행이 없어도 성공.
        try await Session.query(on: database).filter(\.$tokenHash == tokenHash).delete()
    }
}
