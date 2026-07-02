import Foundation
import Testing
@testable import RegistryCore

/// (#72) Mirror & no-GitHub-required 도메인 — 공개 호스트 판정·미러 매핑 해소·위반 판정 엔진(순수·결정론).
@Suite("Mirror 진단(#72)")
struct MirrorDiagnosticsTests {

    // MARK: - PublicSourceHosts

    @Test("공개 소스 호스트 판정 — github·서브도메인 포함, 사설/레지스트리 제외, 부분일치 아님")
    func publicHostDetection() {
        let hosts = PublicSourceHosts.standard
        #expect(hosts.contains("github.com"))
        #expect(hosts.contains("GitHub.com"), "대소문자 무시")
        #expect(hosts.contains("git.enterprise.github.com"), "서브도메인은 공개로 판정")
        #expect(hosts.contains("gitlab.com"))
        #expect(!hosts.contains("registry.swiftregistry.io"), "레지스트리 host는 공개 아님")
        #expect(!hosts.contains("internal.example.com"), "사설 host는 공개 아님")
        #expect(!hosts.contains("notgithub.com"), "suffix는 `.github.com`만 — 부분 문자열 매칭 아님")
    }

    @Test("커스텀 공개 호스트 집합은 표준을 포함하지 않는다")
    func customPublicHosts() {
        let hosts = PublicSourceHosts(hosts: ["git.acme.internal"])
        #expect(hosts.contains("git.acme.internal"))
        #expect(!hosts.contains("github.com"))
    }

    // MARK: - RepositoryURL.host

    @Test("정규형에서 host 추출(정규화 후·포트 제외)")
    func repositoryURLHost() throws {
        #expect(try RepositoryURL("https://github.com/acme/foo").host == "github.com")
        #expect(try RepositoryURL("git@github.com:Acme/Foo.git").host == "github.com", "scp·대문자·.git 정규화 후 host")
        #expect(try RepositoryURL("https://internal.example.com:8443/team/lib").host == "internal.example.com", "포트 제외")
    }

    // MARK: - MirrorMap 해소

    @Test("매핑 해소 — 활성·최소 priority가 이기고, 비활성 제외, 미매치 nil")
    func mirrorMapResolution() throws {
        let url = try RepositoryURL("https://github.com/acme/foo")
        let inactiveOnly = try RepositoryURL("https://github.com/acme/bar")
        let map = MirrorMap([
            MirrorMapping(repositoryURL: url, scope: try Scope("acme"), name: try PackageName("foo-low"), priority: 10),
            MirrorMapping(repositoryURL: url, scope: try Scope("acme"), name: try PackageName("foo"), priority: 1),
            MirrorMapping(repositoryURL: inactiveOnly, scope: try Scope("acme"), name: try PackageName("bar"), priority: 0, isActive: false),
        ])
        #expect(map.mapping(for: url)?.name.value == "foo", "최소 priority 규칙이 이긴다")
        #expect(map.mapping(for: inactiveOnly) == nil, "비활성 규칙은 해소하지 않는다")
        #expect(map.mapping(for: try RepositoryURL("https://github.com/x/y")) == nil, "미매치")
    }

    // MARK: - MirrorDiagnostics 위반 판정

    @Test("의존성 진단 — notPublic·resolved·registryMiss, 입력 순서 보존")
    func evaluateDependencies() throws {
        let ghMapped = try RepositoryURL("https://github.com/acme/foo")
        let ghUnmapped = try RepositoryURL("https://github.com/other/lib")
        let registryHost = try RepositoryURL("https://registry.swiftregistry.io/acme/pkg")
        let map = MirrorMap([
            MirrorMapping(repositoryURL: ghMapped, scope: try Scope("acme"), name: try PackageName("foo")),
        ])
        let result = MirrorDiagnostics.evaluate(dependencies: [ghMapped, ghUnmapped, registryHost], map: map)

        #expect(result.count == 3)
        #expect(result[0].repositoryURL == ghMapped, "입력 순서 보존")
        #expect(result[0].status == .resolved)
        #expect(result[0].resolvedScope?.value == "acme")
        #expect(result[0].resolvedName?.value == "foo")
        #expect(result[1].status == .registryMiss, "공개 호스트 + 매핑 없음 = 위반")
        #expect(result[1].isViolation)
        #expect(result[2].status == .notPublic, "레지스트리/사설 host는 공개 아님")
        #expect(!result[2].isViolation)
    }

    @Test("violations는 registryMiss만 추린다")
    func violationsFilter() throws {
        let ghUnmapped = try RepositoryURL("https://github.com/other/lib")
        let registryHost = try RepositoryURL("https://registry.swiftregistry.io/acme/pkg")
        let result = MirrorDiagnostics.evaluate(dependencies: [ghUnmapped, registryHost], map: MirrorMap())
        let violations = MirrorDiagnostics.violations(result)
        #expect(violations.count == 1)
        #expect(violations.first?.repositoryURL == ghUnmapped)
    }

    @Test("결정론 — 같은 입력은 같은 진단")
    func deterministic() throws {
        let deps = [try RepositoryURL("https://github.com/a/b"), try RepositoryURL("https://gitlab.com/c/d")]
        let map = MirrorMap()
        #expect(MirrorDiagnostics.evaluate(dependencies: deps, map: map) == MirrorDiagnostics.evaluate(dependencies: deps, map: map))
    }
}
