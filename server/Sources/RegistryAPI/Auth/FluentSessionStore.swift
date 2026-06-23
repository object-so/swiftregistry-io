import Fluent
import Foundation
import RegistryCore

/// ``SessionManaging``의 운영 구현. 요청 DB에 바인딩되며 평문은 절대 받지 않고(해시만), 폐기는 멱등이다.
struct FluentSessionStore: SessionManaging {
    let database: any Database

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
