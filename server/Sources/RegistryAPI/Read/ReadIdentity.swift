import Foundation
import Vapor
import RegistryCore

/// Authenticated read context. The principal is checked against the current package in the DAL.
public struct ReadIdentity: Sendable {
    public let principal: PackagePrincipal?
    /// Credential scope summary only; organization membership is not a package authorization.
    public let authorizedOrgIDs: Set<UUID>

    /// **유효 토큰을 제시한 요청자**의 감사용 신원(#183 Part1). 익명/무효 토큰이면 `nil`.
    /// `authorizedOrgIDs`가 비어도(요청 org의 private을 못 봄) `actor`가 있으면 **인증된 요청**이다 —
    /// private 거부 시 `package.read.denied` 감사 대상(익명 프로브는 제외). 인가 판정에는 쓰지 않는다(오직 감사).
    public let actor: ReadActor?

    public init(authorizedOrgIDs: Set<UUID>, actor: ReadActor? = nil, principal: PackagePrincipal? = nil) {
        self.principal = principal
        self.authorizedOrgIDs = authorizedOrgIDs
        self.actor = actor
    }

    /// 자격증명 없음/무효 — public만, 감사 actor 없음.
    public static let anonymous = ReadIdentity(authorizedOrgIDs: [], actor: nil)
}

/// read 요청자의 **감사용** 신원(#183 Part1). 유효 토큰을 제시한 요청에만 존재하며, `label`은 토큰 이름 등
/// **비밀이 아닌** 라벨이다(평문 토큰·비밀 미포함). 인가가 아니라 "누가 거부됐나"를 감사에 남기기 위한 값이다.
public struct ReadActor: Sendable, Equatable {
    public let tokenID: UUID?
    public let userID: UUID?
    public let label: String?

    public init(userID: UUID?, label: String?, tokenID: UUID? = nil) {
        self.tokenID = tokenID
        self.userID = userID
        self.label = label
    }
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

    /// Missing package principal fails closed to public-only, regardless of the organization summary.
    var readAuthorization: ReadAuthorization {
        guard let principal = readIdentity?.principal else { return .anonymous }
        return ReadAuthorization(principal: principal)
    }
}
