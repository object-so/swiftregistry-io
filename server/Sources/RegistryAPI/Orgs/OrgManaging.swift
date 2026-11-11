import Foundation
import RegistryCore

/// 조직·멤버십 관리 영속 계층의 추상화. 운영은 요청 DB에 바인딩된 ``FluentOrgStore``(트랜잭션), 테스트는 스텁을
/// 주입한다(CI엔 DB 없음). **인가는 이 스토어가 트랜잭션 내 권위적 DB 읽기로 강제**한다 — 세션 스냅샷의 역할은
/// 표시용일 뿐, 멤버 변경 권한은 항상 caller의 멤버십 행을 `FOR UPDATE`로 다시 읽어 판정한다(stale-session 차단).
public protocol OrgManaging: Sendable {
    /// 조직 + 생성자의 owner 멤버십 + 필수 감사를 **원자적으로** 만든다. `claimScope`면 PackageScope 점유도 포함한다.
    func createOrg(name: String, slug: String, ownerUserID: UUID, claimScope: Bool) async throws -> OrgSummary
    /// 사용자가 속한 조직 목록(호출자의 역할 포함). 권위적 읽기.
    func listOrgsForUser(_ userID: UUID) async throws -> [OrgMembershipSummary]
    /// **owner 전용**(트랜잭션 내 재확인). 기존 사용자를 추가한다. 미존재→memberNotFound, 중복→alreadyMember.
    func addMember(org: UUID, caller: UUID, targetUserID: UUID, role: MembershipRole) async throws -> MemberSummary
    /// **owner 전용**. 마지막 owner 보호. notFound/memberNotFound/lastOwner.
    func removeMember(org: UUID, caller: UUID, targetUserID: UUID) async throws
    /// **owner 전용**. 마지막 owner 보호. 같은 역할이면 멱등(쓰기 없음). `changed`는 실제 역할 전이가 일어났는지
    /// (no-op이면 false). 멤버 추가/제거/역할 변경은 감사 이벤트 삽입까지 같은 트랜잭션에서 완료해야 한다.
    func changeRole(org: UUID, caller: UUID, targetUserID: UUID, newRole: MembershipRole) async throws -> (member: MemberSummary, changed: Bool)
    /// 조직이 소유한 scope 목록 — caller가 **멤버일 때만**(아니면 notFound). `GET …/scopes` 백엔드.
    func listScopes(org: UUID, caller: UUID) async throws -> [ScopeSummary]
    /// 조직 멤버의 패키지 목록. 공개 패키지는 표시하고 비공개는 현재 package grant/owner-admin 상속을 적용한다.
    /// 비멤버는 notFound이며 반환 UUID는 cap 선택에 사용하는 영속 package ID다.
    /// `GET …/packages` 백엔드.
    func listPackages(org: UUID, caller: UUID) async throws -> [PackageSummary]
    /// 조직의 감사 이벤트를 최신순으로 페이지네이션해 반환한다 — caller가 **owner일 때만**(아니면 notFound).
    /// `action`이 있으면 그 action만 필터. 감사 로그는 민감하므로 멤버가 아닌 **owner 전용**이다(존재/역할 oracle 없음).
    /// 반환 요약은 비밀을 담지 않는다(``AuditEvent`` 기록 단계에서 이미 배제). `GET …/audit` 백엔드.
    func listAuditEvents(org: UUID, caller: UUID, action: String?, page: Int, perPage: Int) async throws -> [AuditSummary]
    /// **owner 전용** 인가·토큰 발급·필수 감사를 하나의 트랜잭션으로 **원자적으로** 수행한다(`#277`, `POST …/tokens` 백엔드).
    /// 인가 확인(FOR UPDATE)과 토큰 삽입을 분리하면, 그 사이에 caller가 강등/제거돼도 여전히 토큰이 발급되는
    /// TOCTOU 경합이 생긴다(Codex #281 P1) — `addMember`/`removeMember`/`changeRole`과 동일하게 행 잠금 안에서
    /// 처리한다. 비owner/비멤버/cross-tenant/미지 org → `OrgStoreError.notFound`(존재/역할 oracle 없음).
    /// `tokenHash` UNIQUE 위반(사실상 불가능)은 `TokenStoreError.hashCollision`.
    func createTokenAsOwner(org: UUID, caller: UUID, name: String, tokenHash: String,
                            scopes: [TokenScope], expiresAt: Date?, packages: [TokenPackageCapability]) async throws -> TokenSummary
    /// 조직의 API 토큰 목록(메타데이터만, 평문/해시 없음) — caller가 **owner일 때만**(아니면 notFound).
    /// `listAuditEvents`와 동일한 owner 전용 읽기 패턴(FOR UPDATE 불필요 — stale 읽기 무해). `GET …/tokens` 백엔드.
    func listTokensAsOwner(org: UUID, caller: UUID) async throws -> [TokenSummary]
    /// 조직 멤버 목록(이메일·이름 포함) — caller가 **owner일 때만**(아니면 notFound). 이메일은 PII라 감사·토큰 목록과
    /// 같은 owner 전용 읽기다. `GET …/members` 백엔드(#289 team).
    func listMembersAsOwner(org: UUID, caller: UUID) async throws -> [MemberListing]
    /// **owner 전용** 인가·토큰 폐기·필수 감사를 하나의 트랜잭션으로 원자적으로 수행한다(`createTokenAsOwner`와 동일하게
    /// TOCTOU 경합 차단 — 인가 확인 중 caller가 강등돼도 그 사이 폐기가 끼어들 수 없다). 멱등(이미 폐기됐어도 성공).
    /// 비owner/비멤버/cross-tenant/미지 org → `OrgStoreError.notFound`. 토큰이 이 조직 소속이 아니면
    /// `TokenStoreError.notFound`. `DELETE …/tokens/:tokenId` 백엔드.
    func revokeTokenAsOwner(org: UUID, caller: UUID, tokenID: UUID) async throws
}

public extension OrgManaging {
    func createTokenAsOwner(org: UUID, caller: UUID, name: String, tokenHash: String,
                            scopes: [TokenScope], expiresAt: Date?) async throws -> TokenSummary {
        try await createTokenAsOwner(org: org, caller: caller, name: name, tokenHash: tokenHash,
                                     scopes: scopes, expiresAt: expiresAt, packages: [])
    }
}

/// 조직 요약(생성 응답 + 목록). `role`은 호출자 기준(생성 시 owner).
public struct OrgSummary: Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let slug: String
    public let role: MembershipRole?
    public let claimedScope: String?
    public let createdAt: Date?

    public init(id: UUID, name: String, slug: String, role: MembershipRole?, claimedScope: String?, createdAt: Date?) {
        self.id = id; self.name = name; self.slug = slug
        self.role = role; self.claimedScope = claimedScope; self.createdAt = createdAt
    }
}

/// 내 소속 조직(역할 포함).
public struct OrgMembershipSummary: Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let slug: String
    public let role: MembershipRole

    public init(id: UUID, name: String, slug: String, role: MembershipRole) {
        self.id = id; self.name = name; self.slug = slug; self.role = role
    }
}

/// 멤버 요약(추가/역할변경 응답).
public struct MemberListing: Sendable, Equatable {
    public let userID: UUID
    public let email: String
    public let name: String
    public let role: MembershipRole
    public let createdAt: Date?

    public init(userID: UUID, email: String, name: String, role: MembershipRole, createdAt: Date?) {
        self.userID = userID; self.email = email; self.name = name; self.role = role; self.createdAt = createdAt
    }
}

public struct MemberSummary: Sendable, Equatable {
    public let userID: UUID
    public let organizationID: UUID
    public let role: MembershipRole
    public let createdAt: Date?

    public init(userID: UUID, organizationID: UUID, role: MembershipRole, createdAt: Date?) {
        self.userID = userID; self.organizationID = organizationID; self.role = role; self.createdAt = createdAt
    }
}

/// 조직이 소유한 scope.
public struct ScopeSummary: Sendable, Equatable {
    public let name: String
    public let createdAt: Date?

    public init(name: String, createdAt: Date?) {
        self.name = name; self.createdAt = createdAt
    }
}

/// 조직 소유 scope에 속한 패키지 요약(대시보드 전용 — 비공개 포함).
public struct PackageSummary: Sendable, Equatable {
    public let id: UUID
    public let scope: String
    public let name: String
    public let visibility: PackageVisibility
    public let createdAt: Date?

    public var versionCount: Int = 0
    public var latestVersion: String?
    public var signed: Bool = false

    public init(id: UUID, scope: String, name: String, visibility: PackageVisibility, createdAt: Date?) {
        self.id = id; self.scope = scope; self.name = name
        self.visibility = visibility; self.createdAt = createdAt
    }
}

/// 감사 이벤트 요약(org 감사 조회 응답). **비밀 미포함**(``AuditEvent`` 기록 단계 보장 — detail/ip에도 시크릿 없음).
public struct AuditSummary: Sendable, Equatable {
    public let id: UUID
    public let action: String
    public let subject: String
    public let outcome: AuditOutcome
    public let actorLabel: String?
    public let detail: String?
    public let ip: String?
    public let createdAt: Date?

    public init(id: UUID, action: String, subject: String, actorLabel: String?, detail: String?, ip: String?, createdAt: Date?,
                outcome: AuditOutcome = .unknown) {
        self.id = id; self.action = action; self.subject = subject
        self.outcome = outcome
        self.actorLabel = actorLabel; self.detail = detail; self.ip = ip; self.createdAt = createdAt
    }
}

/// 조직 스토어 실패 사유. 컨트롤러가 problem+json으로 매핑한다(403은 쓰지 않고 404로 흡수 — 존재/역할 oracle 방지).
public enum OrgStoreError: Error, Sendable, Equatable {
    case invalidSlug        // 422  Organization.init
    case slugTaken          // 409  organizations.slug UNIQUE
    case scopeTaken         // 409  scopes.name UNIQUE(claim)
    case reservedScope      // 422  루트 라우트와 겹쳐 도달 불가(#322) — invalidSlug 와 구분한다
    case notFound           // 404  caller가 멤버 아님/owner 아님/미지 org(oracle 없음)
    case memberNotFound     // 404  대상 사용자가 멤버 아님/미지 사용자
    case alreadyMember      // 409  이미 멤버 추가
    case lastOwner          // 409  마지막 owner 제거/강등
}
