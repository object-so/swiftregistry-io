import Foundation

// MARK: - 공개 소스 호스트 판정 (#72)

/// 공개 소스포지 host 집합. "GitHub 무접근" 목표의 핵심 판정 — 이 host들로 향하는 의존성이 **공개 호스트**이며,
/// 미러로 치환되지 않으면 빌드가 공개 인터넷(특히 `github.com`)에 접근해야 한다.
///
/// 기본은 `github.com`(핵심) + 널리 쓰이는 공개 호스트. 조직/설정별로 집합을 주입해 확장·축소할 수 있다.
/// 서브도메인(`git.example.github.com` 등 self-hosted 엔터프라이즈)도 등록 host의 하위로 보아 공개로 판정한다.
public struct PublicSourceHosts: Sendable, Equatable {
    /// 공개로 취급할 host(소문자·포트 없음).
    public let hosts: Set<String>

    /// 기본 공개 호스트 — `github.com` 핵심 + gitlab.com·bitbucket.org·codeberg.org·sourceforge.net.
    public static let standard = PublicSourceHosts(hosts: [
        "github.com", "gitlab.com", "bitbucket.org", "codeberg.org", "sourceforge.net",
    ])

    public init(hosts: Set<String>) {
        self.hosts = Set(hosts.map(Self.normalize))
    }

    /// 저장할 때와 조회할 때 같은 정규화를 쓴다(소문자 + 끝의 루트 점 제거) — 한쪽만 하면 설정한 값 자신도 찾지 못한다.
    private static func normalize(_ host: String) -> String {
        var h = host.lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }

    /// host가 공개 소스 호스트인가 — 정확 일치 또는 등록 host의 **서브도메인**(`.<host>` suffix).
    public func contains(_ host: String) -> Bool {
        let h = Self.normalize(host)
        return hosts.contains(h) || hosts.contains(where: { h.hasSuffix("." + $0) })
    }
}

// MARK: - 미러 매핑 규칙 (#72)

/// 외부 저장소 URL을 레지스트리 패키지(scope·name)로 치환하는 **미러 매핑 규칙**(순수 도메인).
/// `RegistryAPI`/`RegistryCLI`가 DB(``RepositoryMapping``)·설정에서 이 규칙 집합을 구성해 엔진에 넘긴다.
/// URL 정규화·scope/name canonicalization은 ``RepositoryURL``·``Scope``·``PackageName``을 재사용한다(중복 금지).
public struct MirrorMapping: Sendable, Equatable {
    /// 매핑 대상 저장소(정규형).
    public let repositoryURL: RepositoryURL
    /// 치환될 레지스트리 scope.
    public let scope: Scope
    /// 치환될 레지스트리 package name.
    public let name: PackageName
    /// 우선순위(**낮을수록 우선**). 같은 정규형에 규칙이 여럿이면 활성 중 최소 priority가 이긴다.
    public let priority: Int
    /// 비활성 규칙은 해소에 쓰이지 않는다(보관·감사용).
    public let isActive: Bool

    public init(repositoryURL: RepositoryURL, scope: Scope, name: PackageName,
                priority: Int = 0, isActive: Bool = true) {
        self.repositoryURL = repositoryURL
        self.scope = scope
        self.name = name
        self.priority = priority
        self.isActive = isActive
    }
}

/// 미러 매핑 규칙 집합과 해소 로직(#72). 순수 도메인 — 기존 엔티티 ``MirrorProfile``(org upstream endpoint)과
/// 다른 개념이라 이름을 분리한다.
public struct MirrorMap: Sendable, Equatable {
    public let mappings: [MirrorMapping]

    public init(_ mappings: [MirrorMapping] = []) { self.mappings = mappings }

    /// URL을 해소하는 **활성**·**최우선**(최소 priority) 매핑. 없으면 nil. 결정론적(정규형 동일 비교).
    public func mapping(for url: RepositoryURL) -> MirrorMapping? {
        mappings
            .filter { $0.isActive && $0.repositoryURL == url }
            .min { $0.priority < $1.priority }
    }
}

// MARK: - 위반 판정 엔진 (#72)

/// 한 의존성의 no-github-required 판정 상태. **계약적 표현** — OpenAPI 스키마·CLI 출력·web 리포트에 그대로
/// 노출되므로 raw value를 안정적으로 유지한다(이후 페이즈 #74~#77이 이 값을 그대로 쓴다).
public enum DependencyMirrorStatus: String, Sendable, Codable, Equatable {
    /// 공개 소스 호스트가 아니다(이미 레지스트리 식별자이거나 내부/사설 호스트) → GitHub 무접근 OK.
    case notPublic = "not_public"
    /// 공개 호스트지만 미러 매핑으로 레지스트리로 치환 가능 → 해소됨(OK).
    case resolved = "resolved"
    /// 공개 호스트인데 미러 매핑이 없다 → **위반**(레지스트리 미스, GitHub 접근 필요).
    case registryMiss = "registry_miss"
}

/// 한 의존성의 진단 결과 — 상태와, 해소된 경우 치환된 레지스트리 식별자.
public struct DependencyDiagnosis: Sendable, Equatable {
    public let repositoryURL: RepositoryURL
    public let status: DependencyMirrorStatus
    /// `.resolved`일 때 치환된 레지스트리 scope·name(그 외 nil).
    public let resolvedScope: Scope?
    public let resolvedName: PackageName?

    /// 위반(GitHub 접근 필요)인가.
    public var isViolation: Bool { status == .registryMiss }

    public init(repositoryURL: RepositoryURL, status: DependencyMirrorStatus,
                resolvedScope: Scope? = nil, resolvedName: PackageName? = nil) {
        self.repositoryURL = repositoryURL
        self.status = status
        self.resolvedScope = resolvedScope
        self.resolvedName = resolvedName
    }
}

/// no-github-required 위반 판정 엔진(순수·결정론적, HTTP/IO 없음). 의존성 목록을 공개-호스트 판정 + 미러 해소로 분류한다.
public enum MirrorDiagnostics {
    /// 각 의존성을 진단한다(**입력 순서 보존**).
    /// - `notPublic`: host가 공개 소스 호스트가 아니거나 판별 불가.
    /// - `resolved`: 공개 호스트 + 활성 미러 매핑 존재(→ 그 scope·name으로 치환).
    /// - `registryMiss`: 공개 호스트 + 매핑 없음(위반).
    public static func evaluate(
        dependencies: [RepositoryURL],
        map: MirrorMap,
        publicHosts: PublicSourceHosts = .standard
    ) -> [DependencyDiagnosis] {
        dependencies.map { url in
            guard let host = url.host, publicHosts.contains(host) else {
                return DependencyDiagnosis(repositoryURL: url, status: .notPublic)
            }
            if let mapping = map.mapping(for: url) {
                return DependencyDiagnosis(repositoryURL: url, status: .resolved,
                                           resolvedScope: mapping.scope, resolvedName: mapping.name)
            }
            return DependencyDiagnosis(repositoryURL: url, status: .registryMiss)
        }
    }

    /// 위반(`registryMiss`)만 추린다 — CLI `--deny-public-host`/`--fail-on-registry-miss`(#76)·리포트(#74/#77)용.
    public static func violations(_ diagnoses: [DependencyDiagnosis]) -> [DependencyDiagnosis] {
        diagnoses.filter { $0.isViolation }
    }
}
