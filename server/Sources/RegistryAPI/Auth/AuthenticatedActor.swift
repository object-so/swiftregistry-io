import Foundation
import Vapor
import RegistryCore

/// 세션으로 인증된 주체(사용자 + 소속 조직/역할). `#49`의 Bearer 토큰 신원(``PublishIdentity``)과 **분리된**
/// 세션 기반 actor 경계다. ``SessionGuard``가 채우고, `/api/auth/me` 등 세션 보호 라우트가 소비한다.
public struct AuthenticatedActor: Sendable, Equatable {
    public let userID: UUID
    public let email: String
    public let name: String
    public let memberships: [ActorMembership]

    public init(userID: UUID, email: String, name: String, memberships: [ActorMembership]) {
        self.userID = userID
        self.email = email
        self.name = name
        self.memberships = memberships
    }
}

/// actor가 속한 조직과 역할.
public struct ActorMembership: Sendable, Equatable {
    public let organizationID: UUID
    public let slug: String
    public let name: String
    public let role: MembershipRole

    public init(organizationID: UUID, slug: String, name: String, role: MembershipRole) {
        self.organizationID = organizationID
        self.slug = slug
        self.name = name
        self.role = role
    }
}

struct AuthenticatedActorKey: StorageKey {
    typealias Value = AuthenticatedActor
}

extension Request {
    /// ``SessionGuard``가 인증한 세션 주체(가드 통과 후에만 존재).
    var authenticatedActor: AuthenticatedActor? {
        get { storage[AuthenticatedActorKey.self] }
        set { storage[AuthenticatedActorKey.self] = newValue }
    }
}
