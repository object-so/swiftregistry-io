import Foundation
import RegistryCore

/// 조직의 미러 프로필(``MirrorProfile``: git/registry upstream endpoint) 영속 계층 추상화(#74).
/// ``OrgManaging``와 동형 — **인가는 스토어가 트랜잭션 내 권위적 DB 읽기로 강제**한다(세션 스냅샷 신뢰 안 함).
/// 쓰기(생성/수정/삭제)는 **owner 전용**, 읽기(목록)는 **멤버**면 된다. 비인가/cross-tenant는 404로 흡수(oracle 방지).
/// 설정 쓰기는 필수 감사 이벤트와 같은 트랜잭션으로 저장하며, 감사 실패 시 설정도 롤백한다.
public protocol MirrorManaging: Sendable {
    /// **owner 전용**. org에 미러 프로필을 만든다. 같은 org 내 이름 중복 → `nameTaken`. URL 검증 실패 → `invalidUpstream`.
    func createMirror(org: UUID, caller: UUID, name: String, kind: MirrorKind, upstreamURL: String) async throws -> MirrorSummary
    /// caller가 org **멤버일 때만** 미러 목록(이름 오름차순). 아니면 `notFound`.
    func listMirrors(org: UUID, caller: UUID) async throws -> [MirrorSummary]
    /// **owner 전용**. 미러의 upstream URL을 갱신한다. 미지 mirror/비-owner → `notFound`, URL 검증 실패 → `invalidUpstream`.
    func updateMirror(org: UUID, caller: UUID, mirrorID: UUID, upstreamURL: String) async throws -> MirrorSummary
    /// **owner 전용**. 미러를 삭제한다. 미지 mirror/비-owner → `notFound`.
    func deleteMirror(org: UUID, caller: UUID, mirrorID: UUID) async throws

    /// no-github-required 진단용 — 제출된 의존성 URL을 **레지스트리 미러**(``RepositoryMapping``: canonical URL↔패키지)로
    /// 해소하는 ``MirrorMap``을 만든다(#74). caller가 org **멤버일 때만**(아니면 `notFound`). 매핑은 레지스트리 전역
    /// (canonical_url 유일)이며, 매핑이 있는 의존성만 규칙이 된다. 컨트롤러가 이 맵으로 ``MirrorDiagnostics``를 돌린다.
    func registryMirrorMap(org: UUID, caller: UUID, for dependencies: [RepositoryURL]) async throws -> MirrorMap
}

/// 미러 프로필 요약(CRUD 응답). 자격증명은 담지 않는다(``MirrorProfile``이 upstream URL의 userinfo를 거부).
public struct MirrorSummary: Sendable, Equatable {
    public let id: UUID
    public let organizationID: UUID
    public let name: String
    public let kind: MirrorKind
    public let upstreamURL: String
    public let createdAt: Date?

    public init(id: UUID, organizationID: UUID, name: String, kind: MirrorKind, upstreamURL: String, createdAt: Date?) {
        self.id = id
        self.organizationID = organizationID
        self.name = name
        self.kind = kind
        self.upstreamURL = upstreamURL
        self.createdAt = createdAt
    }
}

/// 미러 스토어 실패 사유. 컨트롤러가 problem+json으로 매핑한다(403은 쓰지 않고 404로 흡수 — 존재/역할 oracle 방지).
public enum MirrorStoreError: Error, Sendable, Equatable {
    case notFound          // 404  caller가 멤버/owner 아님·미지 org·미지 mirror(oracle 없음)
    case nameTaken         // 409  (organization, name) 중복
    case invalidUpstream   // 422  upstream URL 검증 실패(형식/자격증명/부적합 스킴)
}
