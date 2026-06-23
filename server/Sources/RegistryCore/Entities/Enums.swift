/// 엔티티에서 공유하는 도메인 열거형. 모두 String raw value로 저장해 DB·로그에서 안정적이다.

/// 조직 멤버십 역할.
public enum MembershipRole: String, Codable, Sendable, CaseIterable {
    case owner
    case admin
    case member
}

/// 릴리스 아티팩트 종류.
public enum ArtifactKind: String, Codable, Sendable, CaseIterable {
    /// SwiftPM 소스 아카이브(zip).
    case sourceArchive = "source_archive"
    /// 패키지 매니페스트(Package.swift).
    case manifest
    /// 메타데이터(JSON).
    case metadata
}

/// API 토큰 권한 범위. 레거시 `read|write|admin`은 호환을 위해 유지하고(기존 토큰·`AuthGuard(.write)`),
/// Phase 4의 세분화된 `package:*`/`org:*` 스코프를 **추가**한다(flag-day 회피). 인가 판정·레거시 매핑은
/// ``Permission``이 담당한다.
public enum TokenScope: String, Codable, Sendable, CaseIterable {
    case read
    case write
    case admin
    case packageRead = "package:read"
    case packagePublish = "package:publish"
    case packageAdmin = "package:admin"
    case orgRead = "org:read"
    case orgAdmin = "org:admin"
}

/// 미러 업스트림 종류.
public enum MirrorKind: String, Codable, Sendable, CaseIterable {
    case git
    case registry
}
