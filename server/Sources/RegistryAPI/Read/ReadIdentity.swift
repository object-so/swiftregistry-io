import Foundation
import Vapor
import RegistryCore

/// (#50) 한 read 요청의 인가 신원 — **private read가 허용되는 소유 organization id 집합**. ``ReadIdentityMiddleware``가
/// 세션 쿠키(`swr_session`)/Bearer 토큰을 **비-거부**로 해석해 채운다(자격증명이 없거나 무효면 빈 집합 = 익명).
/// 라우트는 이 값에서 ``ReadAuthorization`` predicate를 만들어 ``PackageQuery``의 단일 chokepoint에 주입한다.
public struct ReadIdentity: Sendable {
    /// 이 요청자가 private 패키지를 읽을 수 있는 소유 org id 집합. 비면 익명(public-only).
    public let authorizedOrgIDs: Set<UUID>

    public init(authorizedOrgIDs: Set<UUID>) {
        self.authorizedOrgIDs = authorizedOrgIDs
    }

    /// 자격증명 없음/무효 — public만.
    public static let anonymous = ReadIdentity(authorizedOrgIDs: [])
}

struct ReadIdentityKey: StorageKey {
    typealias Value = ReadIdentity
}

extension Request {
    /// ``ReadIdentityMiddleware``가 해석한 read 신원. 미들웨어가 설치되지 않았거나 미해석이면 nil이며,
    /// ``readAuthorization``이 그 경우 익명(public-only)으로 fail-safe하게 좁힌다.
    var readIdentity: ReadIdentity? {
        get { storage[ReadIdentityKey.self] }
        set { storage[ReadIdentityKey.self] = newValue }
    }

    /// 이 요청의 패키지 read 인가 predicate. 읽기 라우트가 ``PackageQuery``에 주입한다.
    ///
    /// 불변식(fail-safe): ``readIdentity``가 없거나(미들웨어 미설치) 권한 org가 비면 ``ReadAuthorization/anonymous``
    /// (public만). 멤버/토큰이 보유한 org의 private는 그 org id가 ``ReadIdentity/authorizedOrgIDs``에 있을 때만 허용.
    var readAuthorization: ReadAuthorization {
        guard let identity = readIdentity, !identity.authorizedOrgIDs.isEmpty else {
            return .anonymous
        }
        let orgs = identity.authorizedOrgIDs
        return ReadAuthorization { visibility, ownerOrgID in
            visibility == .public || orgs.contains(ownerOrgID)
        }
    }
}
