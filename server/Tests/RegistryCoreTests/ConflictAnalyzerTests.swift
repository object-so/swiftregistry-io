import Foundation
import Testing
@testable import RegistryCore

/// `analyze`의 충돌 분석 로직(#62) — Package.resolved 파싱 + Git↔registry 충돌·scope 매핑 위험을 결정적으로 검증.
@Suite("의존성 충돌 분석(analyze)")
struct ConflictAnalyzerTests {
    /// scope→url을 매핑한 registries.json 구성.
    private func registries(scopes: [String: String] = [:], defaultURL: String? = nil) -> RegistriesConfiguration {
        var config = RegistriesConfiguration()
        if let defaultURL { try? config.setRegistry(scope: nil, url: defaultURL) }
        for (scope, url) in scopes { try? config.setRegistry(scope: scope, url: url) }
        return config
    }

    @Test("Git clone URL에서 owner.repo 식별자를 유도한다(https·scp·.git)")
    func derivesGitRegistryIdentity() {
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/Mona/LinkedList.git") == "mona.linkedlist")
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/mona/LinkedList") == "mona.linkedlist")
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "git@github.com:mona/LinkedList.git") == "mona.linkedlist")
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://x-access-token:SECRET@github.com/mona/LinkedList.git") == "mona.linkedlist")
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "notaurl") == nil)
    }

    @Test("Package.resolved v2 pins(registry/sourceControl)를 파싱한다")
    func parsesPackageResolvedV2() throws {
        let json = """
        {"pins":[
          {"identity":"mona.linkedlist","kind":"registry","location":"mona.LinkedList"},
          {"identity":"swift-nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio.git"}
        ],"version":2}
        """
        let pins = try PackageResolved.parse(Data(json.utf8))
        #expect(pins.count == 2)
        #expect(pins.contains { $0.identity == "mona.linkedlist" && $0.kind == .registry })
        #expect(pins.contains { $0.identity == "swift-nio" && $0.kind == .remoteSourceControl })
    }

    @Test("Package.resolved v1 object.pins(전부 source control)를 파싱한다")
    func parsesPackageResolvedV1() throws {
        let json = """
        {"object":{"pins":[{"package":"SwiftNIO","repositoryURL":"https://github.com/apple/swift-nio.git","state":{}}]},"version":1}
        """
        let pins = try PackageResolved.parse(Data(json.utf8))
        #expect(pins.count == 1)
        #expect(pins[0].kind == .remoteSourceControl)
        #expect(pins[0].identity == "swiftnio")
        #expect(pins[0].location == "https://github.com/apple/swift-nio.git")
    }

    @Test("최상위가 객체가 아니면 오류를 던진다")
    func rejectsNonObjectResolved() {
        #expect(throws: ConflictAnalysisError.self) { try PackageResolved.parse(Data("[]".utf8)) }
    }

    @Test("pins 키가 배열이 아니면(손상 lockfile) 빈 그래프 대신 오류를 던진다(R4-2)")
    func rejectsMalformedPins() throws {
        #expect(throws: ConflictAnalysisError.self) { try PackageResolved.parse(Data(#"{"pins":"oops","version":2}"#.utf8)) }
        #expect(throws: ConflictAnalysisError.self) { try PackageResolved.parse(Data(#"{"object":{"pins":{}},"version":1}"#.utf8)) }
        // pins 섹션 자체가 없으면 손상·플레이스홀더다 — SwiftPM은 의존성이 없어도 `pins: []`를 쓰므로 빈 그래프로 삼키지 않고
        // 오류를 던진다(보안 게이트 fail-closed, #76 리뷰 G2/G3). 진짜 의존성 없음은 `{"pins":[]}`로 표현된다.
        #expect(throws: ConflictAnalysisError.self) { try PackageResolved.parse(Data(#"{"version":2}"#.utf8)) }
        #expect(try PackageResolved.parse(Data(#"{"pins":[],"version":2}"#.utf8)).isEmpty, "빈 pins 배열은 의존성 없음(허용)")
        // pin이 필수 필드(identity/location) 누락이면 throw(R5-1).
        #expect(throws: ConflictAnalysisError.self) {
            try PackageResolved.parse(Data(#"{"pins":[{"kind":"registry","location":"a.b"}],"version":2}"#.utf8))
        }
        #expect(throws: ConflictAnalysisError.self) {
            try PackageResolved.parse(Data(#"{"pins":[{"identity":"a.b","kind":"registry"}],"version":2}"#.utf8))
        }
    }

    @Test("query/fragment 안의 @가 userinfo로 오인되지 않는다(R4-3)")
    func handlesAtInQueryWhenDerivingIdentity() {
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/mona/LinkedList.git?email=a@b.com") == "mona.linkedlist")
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/mona/LinkedList.git#x=a@b") == "mona.linkedlist")
    }

    @Test("대문자 .GIT 접미사도 대소문자 무시로 제거한다(R4-5)")
    func stripsGitSuffixCaseInsensitively() {
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/mona/LinkedList.GIT") == "mona.linkedlist")
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/mona/LinkedList.Git") == "mona.linkedlist")
    }

    @Test("동일 패키지가 Git과 registry 양쪽이면 충돌(오류)로 진단한다(핵심 Acceptance)")
    func detectsGitVsRegistryConflict() {
        let pins = [
            ResolvedPin(identity: "mona.linkedlist", kind: .registry, location: "mona.LinkedList"),
            ResolvedPin(identity: "linkedlist", kind: .remoteSourceControl, location: "https://github.com/mona/LinkedList.git"),
        ]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: registries(scopes: ["mona": "https://reg.example.com"]))
        #expect(report.hasConflict)
        #expect(report.findings.contains { $0.severity == .error && $0.package == "mona.linkedlist" && $0.summary.contains("양쪽으로 선언") })
        // 비밀(토큰)·민감 정보가 출력에 없어야 한다.
        for finding in report.findings { #expect(!(finding.summary.contains("SECRET"))) }
    }

    @Test("충돌이 없으면 빈 리포트(오류 없음)")
    func noConflictForDistinctPackages() {
        let pins = [
            ResolvedPin(identity: "apple.swift-nio", kind: .registry, location: "apple.swift-nio"),
            ResolvedPin(identity: "argumentparser", kind: .remoteSourceControl, location: "https://github.com/apple/swift-argument-parser.git"),
        ]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: registries(scopes: ["apple": "https://reg.example.com"]))
        #expect(!report.hasConflict)
    }

    @Test("registry 의존성의 scope가 미매핑이면 경고한다(fallback 위험)")
    func warnsUnmappedRegistryScope() {
        let pins = [ResolvedPin(identity: "acme.widgets", kind: .registry, location: "acme.widgets")]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: registries(scopes: ["other": "https://reg.example.com"]))
        #expect(!report.hasConflict)
        #expect(report.findings.contains { $0.severity == .warning && $0.summary.contains("acme") && $0.summary.contains("매핑되지 않았습니다") })
    }

    @Test("기본 레지스트리가 있으면 미매핑 scope를 경고하지 않는다")
    func defaultRegistrySuppressesUnmappedWarning() {
        let pins = [ResolvedPin(identity: "acme.widgets", kind: .registry, location: "acme.widgets")]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: registries(defaultURL: "https://reg.example.com"))
        #expect(!report.findings.contains { $0.summary.contains("매핑되지 않았습니다") })
    }

    @Test("Git 의존성 scope가 매핑돼 있으면 registry 해석 가능을 경고한다(fallback 위험)")
    func warnsGitScopeMappedToRegistry() {
        let pins = [ResolvedPin(identity: "linkedlist", kind: .remoteSourceControl, location: "https://github.com/mona/LinkedList.git")]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: registries(scopes: ["mona": "https://reg.example.com"]))
        #expect(!report.hasConflict)
        #expect(report.findings.contains { $0.severity == .warning && $0.package == "mona.linkedlist" && $0.summary.contains("해석될 수 있습니다") })
    }

    @Test("registries.json이 없으면 충돌만 보고하고 scope 경고는 내지 않는다")
    func handlesMissingRegistries() {
        let pins = [
            ResolvedPin(identity: "mona.linkedlist", kind: .registry, location: "mona.LinkedList"),
            ResolvedPin(identity: "linkedlist", kind: .remoteSourceControl, location: "https://github.com/mona/LinkedList.git"),
        ]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: nil)
        #expect(report.hasConflict)   // 충돌은 registries 없이도 탐지
        #expect(!report.findings.contains { $0.summary.contains("매핑되지 않았습니다") })
    }

    @Test("로컬 경로/파일 URL은 식별자를 유도하지 않는다(거짓 충돌 방지)(F1)")
    func rejectsLocalAndFileLocations() {
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "file:///Users/acme/widgets") == nil)
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "/Users/acme/widgets") == nil)
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "../sibling/widgets") == nil)
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "~/dev/widgets") == nil)
    }

    @Test("로컬(localSourceControl) 의존성은 registry와 충돌로 보지 않는다(F1)")
    func localSourceControlDoesNotConflict() {
        // 로컬 경로 의존성 'acme.widgets'와 같은 이름의 registry pin이 있어도 충돌이 아니다(로컬은 원격 Git이 아님).
        let pins = [
            ResolvedPin(identity: "acme.widgets", kind: .registry, location: "acme.widgets"),
            ResolvedPin(identity: "widgets", kind: .localSourceControl, location: "/Users/acme/widgets"),
        ]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: registries(scopes: ["acme": "https://reg.example.com"]))
        #expect(!report.hasConflict)
    }

    @Test("점이 든 repo는 registry 관례(_)로 정규화해 매칭한다(R2-1)")
    func normalizesDottedRepoNames() {
        // GRDB.swift → groue.grdb_swift (registry 패키지명은 점 불허, _로 매핑).
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/groue/GRDB.swift") == "groue.grdb_swift")
        #expect(ConflictAnalyzer.gitRegistryIdentity(for: "https://github.com/groue/GRDB.swift.git") == "groue.grdb_swift")
        // 점 정규화로 Git↔registry 충돌이 탐지돼야 한다.
        let pins = [
            ResolvedPin(identity: "groue.grdb_swift", kind: .registry, location: "groue.grdb_swift"),
            ResolvedPin(identity: "grdb.swift", kind: .remoteSourceControl, location: "https://github.com/groue/GRDB.swift.git"),
        ]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: nil)
        #expect(report.hasConflict)
        #expect(report.findings.contains { $0.severity == .error && $0.package == "groue.grdb_swift" })
    }

    @Test("기본 레지스트리만 있어도 Git pin의 fallback 위험을 경고한다(R2-3)")
    func warnsGitFallbackWithDefaultRegistry() {
        // scope 매핑 없이 기본 레지스트리만 설정 → SCM→registry 변환 fallback 위험을 경고해야 한다.
        let pins = [ResolvedPin(identity: "linkedlist", kind: .remoteSourceControl, location: "https://github.com/mona/LinkedList.git")]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: registries(defaultURL: "https://reg.example.com"))
        #expect(!report.hasConflict)
        #expect(report.findings.contains { $0.severity == .warning && $0.package == "mona.linkedlist" && $0.summary.contains("해석될 수 있습니다") })
    }

    @Test("출력에서 Git URL의 query·fragment 자격증명을 제거한다(F3)")
    func stripsQueryAndFragmentCredentials() {
        let pins = [
            ResolvedPin(identity: "mona.linkedlist", kind: .registry, location: "mona.LinkedList"),
            ResolvedPin(identity: "linkedlist", kind: .remoteSourceControl,
                        location: "https://github.com/mona/LinkedList.git?token=SECRETQ#frag=SECRETF"),
        ]
        let report = ConflictAnalyzer.analyze(pins: pins, registries: nil)
        #expect(report.hasConflict)
        for finding in report.findings {
            #expect(!finding.summary.contains("SECRETQ"), "query 자격증명 노출 금지: \(finding.summary)")
            #expect(!finding.summary.contains("SECRETF"), "fragment 자격증명 노출 금지: \(finding.summary)")
        }
    }
}
