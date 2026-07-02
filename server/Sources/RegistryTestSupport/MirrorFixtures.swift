import Foundation
import RegistryCore

/// (#73) Phase 7 "no-GitHub-required" 수용 검증용 **공유 fixture**. core·api·cli·web 테스트가 모두 참조한다.
/// RegistryCore 미러 도메인(#72)에만 의존하며 IO는 없다. 경로/이름이 바뀌면 상위 계층 테스트에 파급되므로
/// 안정적으로 유지한다(``ReadFixtures``와 동일 규약).
///
/// 그래프: 공개 GitHub 의존성 3개(미러 없으면 위반) + 내부 사설 호스트 1개(이미 GitHub 무접근 = `not_public`).
public enum MirrorFixtures {
    // MARK: - 의존성 그래프

    /// 결정적 의존성 목록(정규형). GitHub 3 + 내부 호스트 1.
    public static let dependencies: [RepositoryURL] = [
        try! RepositoryURL("https://github.com/apple/swift-nio"),
        try! RepositoryURL("https://github.com/apple/swift-log"),
        try! RepositoryURL("https://github.com/vapor/vapor"),
        try! RepositoryURL("https://git.internal.acme.com/team/toolkit"),
    ]

    // MARK: - 미러 맵

    /// 위반을 **해소**하는 미러 매핑(3개 GitHub 의존성 → 레지스트리 scope·name). 내부 호스트는 매핑 불필요.
    public static let resolvingMirrorMap = MirrorMap([
        MirrorMapping(repositoryURL: try! RepositoryURL("https://github.com/apple/swift-nio"),
                      scope: try! Scope("apple"), name: try! PackageName("swift-nio")),
        MirrorMapping(repositoryURL: try! RepositoryURL("https://github.com/apple/swift-log"),
                      scope: try! Scope("apple"), name: try! PackageName("swift-log")),
        MirrorMapping(repositoryURL: try! RepositoryURL("https://github.com/vapor/vapor"),
                      scope: try! Scope("vapor"), name: try! PackageName("vapor")),
    ])

    /// 매핑이 없는 미러 맵 — 모든 GitHub 의존성이 위반(`registry_miss`)이 된다.
    public static let emptyMirrorMap = MirrorMap()

    // MARK: - 골든 진단(결정론)

    /// 미러 없음 → GitHub 의존성 3개 `registry_miss`(위반), 내부 호스트 `not_public`.
    public static var violationDiagnoses: [DependencyDiagnosis] {
        MirrorDiagnostics.evaluate(dependencies: dependencies, map: emptyMirrorMap)
    }

    /// 미러 적용 → GitHub 의존성 3개 `resolved`, 내부 호스트 `not_public` → 위반 0(pass).
    public static var passDiagnoses: [DependencyDiagnosis] {
        MirrorDiagnostics.evaluate(dependencies: dependencies, map: resolvingMirrorMap)
    }

    // MARK: - 원시 Package.resolved (v2) — CLI/파서 계층(#75/#76) 문서화 fixture

    /// SwiftPM `Package.resolved`(version 2) 표현. `location`에 GitHub URL(`.git` 접미)을 담아, 상위 CLI가
    /// 파싱해 ``dependencies``(정규형)와 대조하는 데 쓴다. `identity`/`revision`은 결정적 더미 값이다.
    public static let packageResolvedJSON = """
    {
      "pins" : [
        { "identity" : "swift-nio", "kind" : "remoteSourceControl", "location" : "https://github.com/apple/swift-nio.git", "state" : { "revision" : "0000000000000000000000000000000000000000", "version" : "2.65.0" } },
        { "identity" : "swift-log", "kind" : "remoteSourceControl", "location" : "https://github.com/apple/swift-log.git", "state" : { "revision" : "1111111111111111111111111111111111111111", "version" : "1.6.1" } },
        { "identity" : "vapor", "kind" : "remoteSourceControl", "location" : "https://github.com/vapor/vapor.git", "state" : { "revision" : "2222222222222222222222222222222222222222", "version" : "4.99.0" } },
        { "identity" : "toolkit", "kind" : "remoteSourceControl", "location" : "https://git.internal.acme.com/team/toolkit.git", "state" : { "revision" : "3333333333333333333333333333333333333333", "version" : "1.0.0" } }
      ],
      "version" : 2
    }
    """
}
