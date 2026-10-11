import Foundation
import Testing
@testable import RegistryCore

/// `doctor` 진단 로직(#61) — stub(ProjectFileSystem+FileSafetyIO)로 잘못된 경로·누락/손상 config·미설정·인증을 결정적 검증.
@Suite("레지스트리 진단(doctor)")
struct RegistryDoctorTests {
    /// 탐지(ProjectFileSystem)와 config 읽기(FileSafetyIO)를 모두 제공하는 인메모리 stub.
    private final class StubFS: ProjectFileSystem, FileSafetyIO, @unchecked Sendable {
        var dirs: Set<String>
        var files: Set<String>
        var listing: [String: [String]]
        var store: [String: String]
        init(dirs: Set<String> = [], files: Set<String> = [], listing: [String: [String]] = [:], store: [String: String] = [:]) {
            self.dirs = dirs; self.files = files; self.listing = listing; self.store = store
        }
        func isDirectory(_ path: String) -> Bool { dirs.contains(path) }
        func isFile(_ path: String) -> Bool { files.contains(path) }
        func entries(of directory: String) -> [String] { listing[directory] ?? [] }
        func readIfExists(_ path: String) -> String? { store[path] }
        func exists(_ path: String) -> Bool { store[path] != nil || dirs.contains(path) || files.contains(path) }
        func isSymlink(_ path: String) -> Bool { false }
        func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws {}
        func copy(from source: String, to destination: String) throws {}
        func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T { try body() }
    }

    private let packageConfig = "/pkg/.swiftpm/configuration/registries.json"
    /// `/pkg`를 SwiftPM 패키지로 만드는 stub(선택적으로 registries.json 내용 주입).
    private func packageStub(config: String? = nil) -> StubFS {
        let stub = StubFS(dirs: ["/pkg"], files: ["/pkg/Package.swift"], listing: ["/pkg": ["Package.swift"]])
        if let config { stub.store[packageConfig] = config }
        return stub
    }

    @Test("네이티브 doctor의 기존 항목·종료 판정을 유지하고 백엔드를 추가한다")
    func nativeBackendReport() throws {
        var config = RegistriesConfiguration()
        try config.setRegistry(scope: nil, url: "https://acme.jfrog.io/registry")
        try config.setAuthentication(host: "acme.jfrog.io")
        let stub = packageStub(config: String(decoding: try config.serialized(), as: UTF8.self))
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.jfrogURLs.isEmpty)
        #expect(!report.hasError)
        #expect(!report.hasWarning)
        #expect(report.items.contains { $0.title == "기본 레지스트리" && $0.detail == "https://acme.jfrog.io" })
        #expect(report.items.contains { $0.detail?.contains("네이티브 Swift Registry") == true })
    }

    @Test("대소문자만 다른 인증 키는 «선언됨»으로 보고하지 않는다(SwiftPM 은 소문자 키로 정확히 조회한다)")
    func authenticationKeyCaseIsNotDeclared() throws {
        let url = "https://packages.example.com/artifactory/api/swift/swift-virtual"
        let contents = #"{"version":1,"registries":{"[default]":{"url":"\#(url)"}},"authentication":{"PACKAGES.EXAMPLE.COM":{"type":"token"}}}"#
        let stub = packageStub(config: contents)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.items.contains { $0.title.hasSuffix("백엔드") && $0.detail?.contains("인증 선언 누락") == true })
        #expect(!report.items.contains { $0.detail?.contains("인증 선언됨") == true })
        // 같은 리포트의 인증 요약과 어긋나지 않는다.
        #expect(report.items.contains { $0.title.contains("인증이 선언되지") })
    }

    @Test("mirrors.json 이 있는데 SwiftPM 이 거부하는 형태면 오류로 보고한다")
    func unhealthyMirrorsFileIsAnError() throws {
        var config = RegistriesConfiguration()
        try config.setRegistry(scope: nil, url: "https://packages.example.com/artifactory/api/swift/swift-virtual")
        try config.setAuthentication(host: "packages.example.com")
        let stub = packageStub(config: String(decoding: try config.serialized(), as: UTF8.self))
        let mirrorsPath = "/pkg/.swiftpm/configuration/mirrors.json"
        for broken in ["{ not json", #"{"version":1,"object":"nope"}"#] {
            stub.store[mirrorsPath] = broken
            let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
            #expect(report.hasError, "\(broken)")
            #expect(report.items.contains { $0.severity == .error && $0.title.contains("mirrors.json") })
        }
        // 파일이 없는 것은 오류가 아니다(fallback 경고만).
        stub.store[mirrorsPath] = nil
        #expect(!RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub).hasError)
        // 매핑이 빈 mirrors.json 은 없는 것과 같다 — fallback 경고가 남아야 한다.
        stub.store[mirrorsPath] = #"{"version":1,"object":[]}"#
        let empty = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!empty.hasError)
        #expect(empty.items.contains { $0.severity == .warning && $0.title.contains("fallback") })
    }

    @Test("미러 진단을 끈 호출도 registries.json 의 나머지 진단(인증 요약)은 그대로 낸다")
    func registriesDiagnosisContinuesWithoutMirrors() throws {
        var config = RegistriesConfiguration()
        try config.setRegistry(scope: nil, url: "https://packages.example.com/artifactory/api/swift/swift-virtual")
        let stub = packageStub(config: String(decoding: try config.serialized(), as: UTF8.self))
        stub.store["/pkg/.swiftpm/configuration/mirrors.json"] = "{ not json"
        var items: [DiagnosticItem] = []
        var urls: [String] = []
        RegistryDoctor.diagnoseConfiguration(at: packageConfig, prefix: "", io: stub, into: &items, jfrogURLs: &urls, includeMirrors: false)
        // 깨진 mirrors.json 은 보지 않지만, 인증이 선언되지 않았다는 진단은 빠지지 않는다.
        #expect(!items.contains { $0.title.contains("mirrors.json") })
        #expect(items.contains { $0.title.contains("인증이 선언되지") })
    }

    @Test("한 디렉터리의 Xcode 산출물을 전부 진단한다(첫 번째 하나만 보지 않는다)")
    func diagnosesEveryXcodeArtifact() throws {
        let jfrog = "https://packages.example.com/artifactory/api/swift/swift-virtual"
        func config(_ url: String) throws -> String {
            var config = RegistriesConfiguration()
            try config.setRegistry(scope: nil, url: url)
            return String(decoding: try config.serialized(), as: UTF8.self)
        }
        let first = "/app/A.xcworkspace/xcshareddata/swiftpm/configuration/registries.json"
        let second = "/app/B.xcworkspace/xcshareddata/swiftpm/configuration/registries.json"
        let stub = StubFS(dirs: ["/app", "/app/A.xcworkspace", "/app/B.xcworkspace"],
                          listing: ["/app": ["A.xcworkspace", "B.xcworkspace"]])
        stub.store[first] = try config("https://registry.example.com")
        stub.store[second] = try config(jfrog)
        let report = RegistryDoctor.diagnose(path: "/app", fileSystem: stub, io: stub)
        // 둘째 워크스페이스의 JFrog 레지스트리가 리포트(와 연결 점검 대상)에 들어온다.
        #expect(report.jfrogURLs == [jfrog])
        #expect(report.items.contains { $0.title.hasPrefix("[Xcode(A.xcworkspace)]") })
        #expect(report.items.contains { $0.title.hasPrefix("[Xcode(B.xcworkspace)]") })
        // 둘째의 설정이 깨져 있으면 오류로 드러난다.
        stub.store[second] = "{ not json"
        #expect(RegistryDoctor.diagnose(path: "/app", fileSystem: stub, io: stub).hasError)
    }

    @Test("registries.json 이 없어도 깨진 mirrors.json 은 오류로 보고한다")
    func brokenMirrorsReportedWithoutRegistries() {
        let stub = packageStub()
        stub.store["/pkg/.swiftpm/configuration/mirrors.json"] = "{ not json"
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.title.contains("mirrors.json에 문제") })
    }

    @Test("JFrog 식별은 퍼센트 인코딩된 고정 경로 조각을 같은 경로로 본다")
    func identifiesPercentEncodedJFrogPath() {
        #expect(RegistryBackend.identify("https://example.com/%61rtifactory/api/swift/repo").kind == .jfrog)
        #expect(RegistryBackend.identify("https://example.com/artifactory/api/sw%69ft/repo").kind == .jfrog)
        #expect(RegistryBackend.identify("https://example.com/other/api/swift/repo").kind == .native)
    }

    @Test("공개 호스트 판정은 끝의 루트 점을 같은 호스트로 본다")
    func publicHostIgnoresTrailingDot() {
        #expect(PublicSourceHosts.standard.contains("github.com."))
        #expect(PublicSourceHosts.standard.contains("Git.GitHub.com."))
        #expect(!PublicSourceHosts.standard.contains("example.com."))
        // 끝에 점을 붙여 설정한 호스트도 같은 정규화로 저장된다.
        let configured = PublicSourceHosts(hosts: ["GitHub.Example.com."])
        #expect(configured.contains("github.example.com."))
        #expect(configured.contains("git.github.example.com"))
    }

    @Test("워크스페이스 멤버는 감싸는 그룹 기준으로 해석한다 — 중첩 그룹의 프로젝트를 루트의 같은 이름과 혼동하지 않는다")
    func workspaceMembersFollowGroupNesting() {
        let stub = StubFS()
        stub.store["/app/App.xcworkspace/contents.xcworkspacedata"] = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Workspace version = "1.0">
           <Group location = "group:Sub" name = "Sub">
              <FileRef location = "group:App.xcodeproj"></FileRef>
              <Group location = "container:Other">
                 <FileRef location = "group:Lib.xcodeproj"/>
              </Group>
           </Group>
           <FileRef location = "group:Root.xcodeproj"></FileRef>
           <FileRef location = "absolute:/abs/Abs.xcodeproj"></FileRef>
           <FileRef location = "group:README.md"></FileRef>
        </Workspace>
        """
        #expect(XcodeWorkspaceMembers.projectLocations(workspacePath: "/app/App.xcworkspace", io: stub)
            == ["/app/Sub/App.xcodeproj", "/app/Other/Lib.xcodeproj", "/app/Root.xcodeproj", "/abs/Abs.xcodeproj"])
        #expect(XcodeWorkspaceMembers.projectLocations(workspacePath: "/app/Missing.xcworkspace", io: stub) == nil)
        // Xcode 가 쓰는 형태가 아닌 것이 섞이면 해석하지 않는다(nil = 아무것도 제외하지 않음).
        func members(_ body: String) -> [String]? {
            stub.store["/app/X.xcworkspace/contents.xcworkspacedata"] = "<Workspace version = \"1.0\">\(body)</Workspace>"
            return XcodeWorkspaceMembers.projectLocations(workspacePath: "/app/X.xcworkspace", io: stub)
        }
        #expect(members(#"<FileRef location = "group:A.xcodeproj"></FileRef>"#) == ["/app/A.xcodeproj"])
        #expect(members(#"<!-- <FileRef location = "group:A.xcodeproj"/> -->"#) == nil)
        #expect(members(#"<![CDATA[<FileRef location = "group:A.xcodeproj"/>]]>"#) == nil)
        #expect(members(#"<FileRef location = 'group:A.xcodeproj'/>"#) == nil)
        #expect(members(#"<FileRef location = "group:A&amp;B.xcodeproj"/>"#) == nil)
        #expect(members(#"<Other><FileRef location = "group:A.xcodeproj"/></Other>"#) == nil)
        #expect(members(#"<Group location = "group:Sub"><FileRef location = "group:A.xcodeproj"/>"#) == nil)
        #expect(members(#"</Group><FileRef location = "group:A.xcodeproj"/>"#) == nil)
        // 루트(Workspace) 밖의 참조, 루트가 둘인 문서, 루트가 없는 문서는 해석하지 않는다.
        #expect(members(#"</Workspace><FileRef location = "group:A.xcodeproj"/><Workspace>"#) == nil)
        #expect(members(#"</Workspace><Workspace><FileRef location = "group:A.xcodeproj"/>"#) == nil)
        stub.store["/app/X.xcworkspace/contents.xcworkspacedata"] = #"<Workspace version = "1.0"></Workspace><FileRef location = "group:A.xcodeproj"/>"#
        #expect(XcodeWorkspaceMembers.projectLocations(workspacePath: "/app/X.xcworkspace", io: stub) == nil)
        stub.store["/app/X.xcworkspace/contents.xcworkspacedata"] = #"<FileRef location = "group:A.xcodeproj"/>"#
        #expect(XcodeWorkspaceMembers.projectLocations(workspacePath: "/app/X.xcworkspace", io: stub) == nil)
    }

    @Test("JFrog 백엔드·인증·fallback 진단")
    func jfrogBackendReport() throws {
        let url = "https://packages.example.com/artifactory/api/swift/swift-virtual"
        var config = RegistriesConfiguration()
        try config.setRegistry(scope: "acme", url: url)
        let stub = packageStub(config: String(decoding: try config.serialized(), as: UTF8.self))
        var report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.jfrogURLs == [url])
        #expect(report.items.contains { $0.detail?.contains("이름으로 추정") == true })
        #expect(report.items.contains { $0.title.contains("인증이 선언되지") })
        #expect(report.items.contains { $0.title.contains("fallback") })
        #expect(!report.hasError)
        try config.setAuthentication(host: "packages.example.com")
        stub.store[packageConfig] = String(decoding: try config.serialized(), as: UTF8.self)
        let mirrorsPath = "/pkg/.swiftpm/configuration/mirrors.json"
        stub.store[mirrorsPath] = #"{"version":1,"object":[{"original":"https://github.com/acme/pkg","mirror":"https://internal.example.com/pkg"}]}"#
        report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasWarning)
        // 매핑이 있어도 «의존성 전체를 덮는다»고 말하지 않고, 그것을 판정하는 명령으로 안내한다.
        #expect(report.items.contains { $0.title.contains("mirrors.json 매핑 1개") && $0.detail?.contains("mirror check") == true })
        stub.store[mirrorsPath] = #"{"version":1,"object":[{"original":"https://internal.example.com/pkg","mirror":"git@github.com:acme/pkg.git"}]}"#
        report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.items.contains { $0.title.contains("공개 소스 호스트") })
        #expect(!report.hasError)
    }

    @Test("존재하지 않는 경로는 오류로 진단한다(핵심 Acceptance)")
    func diagnosesBadPath() {
        let report = RegistryDoctor.diagnose(path: "/nope", fileSystem: StubFS(), io: StubFS())
        #expect(report.hasError)
        #expect(report.items.first?.severity == .error)
    }

    @Test("프로젝트 종류를 알 수 없으면 경고한다")
    func diagnosesUnknownProject() {
        let stub = StubFS(dirs: ["/x"], listing: ["/x": ["README.md"]])
        let report = RegistryDoctor.diagnose(path: "/x", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.hasWarning)
    }

    @Test("registries.json이 없으면 경고한다")
    func diagnosesMissingConfig() {
        let stub = packageStub()
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.items.contains { $0.severity == .warning && $0.title.contains("없습니다") })
    }

    @Test("손상된 registries.json은 오류로 진단한다")
    func diagnosesCorruptConfig() {
        let stub = packageStub(config: "{not valid json")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("손상") })
    }

    @Test("레지스트리가 설정되지 않으면 GitHub fallback 경고를 낸다")
    func diagnosesNoRegistry() {
        let stub = packageStub(config: "{\"registries\":{},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.items.contains { $0.severity == .warning && ($0.detail ?? "").contains("fallback") })
    }

    @Test("기본 레지스트리는 OK, 인증 미선언이면 login 안내 경고")
    func diagnosesConfiguredRegistryWithoutAuth() {
        let stub = packageStub(config: "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.items.contains { $0.severity == .ok && $0.title.contains("기본 레지스트리") })
        #expect(report.items.contains { $0.severity == .warning && $0.title.contains("인증") })
    }

    @Test("인증이 선언된 레지스트리는 OK로 진단하고 자격증명 값은 출력하지 않는다")
    func diagnosesDeclaredAuthWithoutExposingSecrets() {
        // authentication에 토큰 유사 값이 있어도 doctor는 host만 보고하고 값을 노출하지 않는다.
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{\"reg.example.com\":{\"type\":\"token\",\"token\":\"ghp_SHOULD_NOT_APPEAR\"}},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.items.contains { $0.severity == .ok && $0.title.contains("인증 선언됨") })
        for item in report.items {
            #expect(!(item.detail ?? "").contains("ghp_SHOULD_NOT_APPEAR"), "자격증명 값 노출 금지: \(item.detail ?? "")")
            #expect(!item.title.contains("ghp_SHOULD_NOT_APPEAR"))
        }
    }

    @Test("Xcode 프로젝트는 Xcode 설정 위치를 진단 대상으로 삼는다")
    func diagnosesXcodeConfigLocation() {
        let stub = StubFS(dirs: ["/app", "/app/App.xcworkspace"], listing: ["/app": ["App.xcworkspace"]])
        let report = RegistryDoctor.diagnose(path: "/app", fileSystem: stub, io: stub)
        // 설정 파일이 없으므로 경고가 나야 하고, 그 경로는 Xcode 위치여야 한다.
        #expect(report.items.contains { ($0.detail ?? "").contains("App.xcworkspace/xcshareddata/swiftpm/configuration/registries.json") })
    }

    @Test("무효한/자격증명 포함 레지스트리 URL은 오류로 진단하고 값을 가린다(R1·R5·R2-4)")
    func diagnosesInvalidOrCredentialURL() {
        // http(무효) + userinfo 포함(무효) — setup이 거부하는 값이므로 오류(exit 1), 출력에 비밀 미노출.
        let stub = packageStub(config: "{\"registries\":{\"[default]\":{\"url\":\"http://insecure.example.com\"},\"Acme\":{\"url\":\"https://user:s3cr3t@reg.example.com\"}},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("URL이 유효하지 않습니다") })
        for item in report.items { #expect(!(item.detail ?? "").contains("s3cr3t"), "userinfo 노출 금지: \(item.detail ?? "")") }
    }

    @Test("type 없는 인증 항목({})은 오류로 진단한다(SwiftPM은 type 필수 — 파일 로드 불가)(R2-1·R3-4)")
    func diagnosesAuthEntryWithoutType() {
        // host 키는 있으나 빈 객체({}) — SwiftPM은 authentication 항목에 type을 요구(keyNotFound)해 파일 전체 로드에
        // 실패하므로, 단순 '미인증'이 아니라 오류(거짓 OK·거짓 통과 금지).
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{\"reg.example.com\":{}},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("type이 유효하지 않습니다") })
    }

    @Test("레지스트리 항목 값이 객체가 아니면 오류로 진단한다(R3-1)")
    func diagnosesNonObjectRegistryEntry() {
        // {"[default]":"https://…"} — 값이 문자열 → SwiftPM decode 실패 → 오류(미싱 url 경고로 삼키지 않음).
        let stub = packageStub(config: "{\"registries\":{\"[default]\":\"https://reg.example.com\"},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("항목이 객체가 아닙니다") })
    }

    @Test("앞뒤 공백이 있는 scope 키는 트리밍 없이 거부한다(R3-2)")
    func diagnosesUntrimmedScopeKey() {
        // " Acme " — SwiftPM은 JSON 키 원문을 검증하므로 거부. 트리밍 후 통과시키면 안 된다.
        let stub = packageStub(config: "{\"registries\":{\" Acme \":{\"url\":\"https://reg.example.com\"}},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("scope 키") && $0.title.contains("유효하지 않습니다") })
    }

    @Test("registries 섹션이 없거나 null이면 오류로 진단한다(R3-3)")
    func diagnosesMissingRegistriesSection() {
        // 누락 → SwiftPM keyNotFound. (빈 객체 {}는 별도 테스트에서 유효한 fallback 경고.)
        let missing = packageStub(config: "{\"authentication\":{},\"version\":1}")
        let missingReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: missing, io: missing)
        #expect(missingReport.hasError)
        #expect(missingReport.items.contains { $0.severity == .error && $0.title.contains("registries 섹션이 없습니다") })
        // null → SwiftPM valueNotFound.
        let nullStub = packageStub(config: "{\"registries\":null,\"authentication\":{},\"version\":1}")
        let nullReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: nullStub, io: nullStub)
        #expect(nullReport.hasError)
    }

    @Test("authentication 항목이 객체가 아니면 오류로 진단한다(R3-4)")
    func diagnosesMalformedAuthEntry() {
        // host 값이 문자열 → SwiftPM decode 실패 → 오류(미인증 경고로 삼키지 않음).
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{\"reg.example.com\":\"tok\"},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("항목이 객체가 아닙니다") })
    }

    @Test("version이 누락·다른 값·비정수면 오류로 진단한다(R3-5)")
    func diagnosesInvalidVersion() {
        // version=2 → SwiftPM "invalid version: 2".
        let v2 = packageStub(config: "{\"registries\":{},\"authentication\":{},\"version\":2}")
        let v2Report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: v2, io: v2)
        #expect(v2Report.hasError)
        #expect(v2Report.items.contains { $0.severity == .error && $0.title.contains("version 필드가 유효하지 않습니다") })
        // version 누락 → SwiftPM keyNotFound.
        let missing = packageStub(config: "{\"registries\":{},\"authentication\":{}}")
        let missingReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: missing, io: missing)
        #expect(missingReport.hasError)
    }

    @Test("정수값 JSON version(1.0·1e0)은 수용한다(거짓 오류 금지)(R4-4)")
    func diagnosesIntegralVersionAccepted() {
        // SwiftPM은 1.0/1e0을 Int 1로 decode하므로 doctor도 거짓 오류로 막지 않는다.
        for lexeme in ["1.0", "1e0"] {
            let stub = packageStub(config: "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{},\"version\":\(lexeme)}")
            let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
            #expect(!report.items.contains { $0.title.contains("version 필드가 유효하지 않습니다") }, "version=\(lexeme) 수용해야 함")
            #expect(report.items.contains { $0.severity == .ok && $0.title.contains("기본 레지스트리") })
        }
    }

    @Test("security/replaceScmWithRegistry 타입이 틀리면 오류로 진단한다(R4-1)")
    func diagnosesMalformedOptionalTopLevelFields() {
        // security가 배열 → SwiftPM decode 실패.
        let badSecurity = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":[],\"version\":1}")
        let securityReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: badSecurity, io: badSecurity)
        #expect(securityReport.hasError)
        #expect(securityReport.items.contains { $0.severity == .error && $0.title.contains("security 필드가 객체가 아닙니다") })
        // replaceScmWithRegistry가 문자열 → SwiftPM type mismatch.
        let badReplace = packageStub(config: "{\"registries\":{},\"authentication\":{},\"replaceScmWithRegistry\":\"yes\",\"version\":1}")
        let replaceReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: badReplace, io: badReplace)
        #expect(replaceReport.hasError)
        #expect(replaceReport.items.contains { $0.severity == .error && $0.title.contains("replaceScmWithRegistry가 불리언이 아닙니다") })
    }

    @Test("인증 키를 SwiftPM처럼 소문자 host:port로 정규화해 매칭한다(R4-2)")
    func diagnosesAuthKeyHostPortNormalization() {
        // 레지스트리는 대문자 host+포트, authentication은 소문자 host:port — SwiftPM은 매칭하므로 doctor도 OK여야 한다.
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://LOCALHOST:8443\"}},\"authentication\":{\"localhost:8443\":{\"type\":\"token\"}},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.items.contains { $0.severity == .ok && $0.title.contains("레지스트리 인증 선언됨") })
        #expect(!report.items.contains { $0.severity == .warning && $0.title.contains("인증") }, "정규화로 인증 매칭 → 거짓 경고 금지")
    }

    @Test("loginAPIPath가 문자열이 아니면 오류로 진단한다(R5-1)")
    func diagnosesMalformedLoginAPIPath() {
        // type은 valid지만 loginAPIPath가 숫자 → SwiftPM은 String으로 decode하다 실패.
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{\"reg.example.com\":{\"type\":\"token\",\"loginAPIPath\":123}},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("loginAPIPath가 문자열이 아닙니다") })
    }

    @Test("supportsAvailability가 불리언이 아니면 오류로 진단한다(R5-2)")
    func diagnosesMalformedSupportsAvailability() {
        // url은 valid지만 supportsAvailability가 문자열 → SwiftPM은 Bool로 decode하다 실패.
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\",\"supportsAvailability\":\"false\"}},\"authentication\":{},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("supportsAvailability가 불리언이 아닙니다") })
    }

    @Test("security 직접 하위가 객체가 아니면 오류, 유효 security는 미검증 경고(R5-3)")
    func diagnosesSecuritySubkeys() {
        // security.default가 배열 → SwiftPM decode 실패 → 오류.
        let bad = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"default\":[]},\"version\":1}")
        let badReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: bad, io: bad)
        #expect(badReport.hasError)
        #expect(badReport.items.contains { $0.severity == .error && $0.title.contains("security.default가 객체가 아닙니다") })
        // 구조가 유효한 security는 오류 없이, 깊은 서명 정책 미검증을 경고로 알린다(거짓 clean 금지).
        let ok = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"default\":{}},\"version\":1}")
        let okReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: ok, io: ok)
        #expect(!okReport.hasError)
        #expect(okReport.items.contains { $0.severity == .warning && $0.title.contains("security 서명 정책의 enum 값은 doctor가 검증하지 않습니다") })
    }

    @Test("security의 nested policy 객체(default.signing·override 항목)가 비-객체면 오류로 진단한다(R6-1)")
    func diagnosesNestedSecurityMalformed() {
        // default.signing이 문자열 → SwiftPM decode 실패.
        let badSigning = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"default\":{\"signing\":\"x\"}},\"version\":1}")
        let signingReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: badSigning, io: badSigning)
        #expect(signingReport.hasError)
        #expect(signingReport.items.contains { $0.severity == .error && $0.title.contains("security.default.signing이 객체가 아닙니다") })
        // registryOverrides 항목이 문자열 → SwiftPM decode 실패.
        let badOverride = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"registryOverrides\":{\"reg.example.com\":\"x\"}},\"version\":1}")
        let overrideReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: badOverride, io: badOverride)
        #expect(overrideReport.hasError)
        #expect(overrideReport.items.contains { $0.severity == .error && $0.title.contains("registryOverrides") && $0.title.contains("객체가 아닙니다") })
    }

    @Test("security의 미지(미디코드) 키는 오류가 아니다(SwiftPM이 무시)(R7-2)")
    func diagnosesUnknownSecurityKeyIsNotError() {
        // futureFlag는 SwiftPM Security 디코더가 무시하는 미지 키 → 거짓 오류로 막으면 안 된다.
        let stub = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"futureFlag\":true},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
    }

    @Test("scopeOverrides의 무효 scope 키는 오류로 진단한다(R7-1)")
    func diagnosesInvalidScopeOverrideKey() {
        // SwiftPM은 scopeOverrides 키를 Scope로 decode → "Bad Scope!"는 거부.
        let stub = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"scopeOverrides\":{\"Bad Scope!\":{}}},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("scopeOverrides 키") && $0.title.contains("유효한 scope가 아닙니다") })
    }

    @Test("signing의 알려진 필드 타입이 틀리면 오류로 진단한다(R7-3)")
    func diagnosesMalformedSigningFieldTypes() {
        // includeDefaultTrustedRootCertificates가 문자열 → SwiftPM decode 실패.
        let badBool = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"default\":{\"signing\":{\"includeDefaultTrustedRootCertificates\":\"yes\"}}},\"version\":1}")
        let boolReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: badBool, io: badBool)
        #expect(boolReport.hasError)
        #expect(boolReport.items.contains { $0.severity == .error && $0.title.contains("includeDefaultTrustedRootCertificates가 불리언이 아닙니다") })
        // validationChecks가 배열 → SwiftPM decode 실패.
        let badChecks = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"default\":{\"signing\":{\"validationChecks\":[]}}},\"version\":1}")
        let checksReport = RegistryDoctor.diagnose(path: "/pkg", fileSystem: badChecks, io: badChecks)
        #expect(checksReport.hasError)
        #expect(checksReport.items.contains { $0.severity == .error && $0.title.contains("validationChecks가 객체가 아닙니다") })
    }

    @Test("[default]가 null이면 '기본 없음'으로 보고 오류가 아니다(R7-4)")
    func diagnosesNullDefaultRegistryAsAbsent() {
        // SwiftPM은 [default]를 decodeIfPresent로 읽으므로 null은 부재(유효) — 오류로 막으면 안 된다.
        let stub = packageStub(config: "{\"registries\":{\"[default]\":null},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(!report.items.contains { $0.severity == .error && $0.title.contains("항목이 객체가 아닙니다") })
    }

    @Test("[default]만 null이면(유효 레지스트리 0) fallback 경고를 낸다(R8-1)")
    func diagnosesClearedDefaultRegistryWarns() {
        // {"[default]":null}은 유효하나 사용 가능한 레지스트리가 없음 → 빈 registries와 동일하게 경고(오류 아님).
        let stub = packageStub(config: "{\"registries\":{\"[default]\":null},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.items.contains { $0.severity == .warning && $0.title.contains("레지스트리가 설정되지 않았습니다") })
    }

    @Test("앞뒤 공백이 있는 레지스트리 URL은 오류로 진단한다(R8-2)")
    func diagnosesWhitespacePaddedURL() {
        // " https://reg.example.com " — SwiftPM의 URL decode는 공백을 거부 → trim 전 raw로 잡아 오류.
        let stub = packageStub(config: "{\"registries\":{\"[default]\":{\"url\":\" https://reg.example.com \"}},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("앞뒤 공백이 있습니다") })
    }

    @Test("security override 항목이 null이면 오류로 진단한다(R8-3)")
    func diagnosesNullSecurityOverrideEntry() {
        // SwiftPM은 override 값을 필수 policy 객체로 decode → null은 로드 실패 → 오류.
        let stub = packageStub(config: "{\"registries\":{},\"authentication\":{},\"security\":{\"registryOverrides\":{\"reg.example.com\":null}},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("registryOverrides") && $0.title.contains("객체가 아닙니다") })
    }

    @Test("대소문자만 다른 중복 scope 키는 모호로 경고한다(R5-4)")
    func diagnosesCaseInsensitiveDuplicateScopes() {
        // Acme/acme가 서로 다른 URL → SwiftPM은 하나만 적용(모호) → 경고.
        let config = "{\"registries\":{\"Acme\":{\"url\":\"https://a.example.com\"},\"acme\":{\"url\":\"https://b.example.com\"}},\"authentication\":{},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.items.contains { $0.severity == .warning && $0.title.contains("대소문자만 다른 중복 scope 키") && ($0.detail ?? "").contains("Acme") && ($0.detail ?? "").contains("acme") })
    }

    @Test("mixed root에서 Package.swift 파일을 직접 지정해도 Xcode 위치를 진단한다(R4-3)")
    func diagnosesMixedRootViaPackageSwiftFilePath() {
        // `doctor --path /mix/Package.swift` — 파일 직접 지정. detection.root(/mix)로 sibling workspace를 찾아야 한다.
        let stub = StubFS(dirs: ["/mix", "/mix/App.xcworkspace"],
                          files: ["/mix/Package.swift"],
                          listing: ["/mix": ["App.xcworkspace", "Package.swift"]])
        stub.store["/mix/.swiftpm/configuration/registries.json"] =
            "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{},\"version\":1}"
        let report = RegistryDoctor.diagnose(path: "/mix/Package.swift", fileSystem: stub, io: stub)
        #expect(report.items.contains { $0.severity == .ok && $0.title.contains("[SwiftPM] registries.json 발견") })
        #expect(report.items.contains {
            $0.severity == .warning && $0.title.contains("[Xcode]")
                && ($0.detail ?? "").contains("App.xcworkspace/xcshareddata/swiftpm/configuration/registries.json")
        })
    }

    @Test("registries 섹션이 객체가 아니면(스키마 오류) 오류로 진단한다(R2-2)")
    func diagnosesMalformedRegistriesSection() {
        // 유효 JSON이지만 registries가 배열 → 도구가 쓸 수 없는 구조적 손상 → 오류(exit 1).
        let stub = packageStub(config: "{\"registries\":[],\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("registries 섹션이 객체가 아닙니다") })
    }

    @Test("SE-0292 위반 scope 키는 오류로 진단한다(R2-5)")
    func diagnosesInvalidScopeKey() {
        // "Bad Scope!"는 유효 URL이지만 scope 문법 위반 → setRegistry가 거부하므로 오류.
        let stub = packageStub(config: "{\"registries\":{\"Bad Scope!\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("scope 키") && $0.title.contains("유효하지 않습니다") })
    }

    @Test("mixed root(Package.swift+xcworkspace)는 Xcode 설정 위치도 진단한다(R2-3)")
    func diagnosesMixedRootChecksXcodeLocation() {
        // Package.swift + App.xcworkspace 공존. package config는 있고 xcode config는 없음 →
        // doctor가 Xcode 위치까지 검사해 "없음"을 [Xcode] 경고로 보고해야 한다(setup xcode가 쓴 설정을 놓치지 않도록).
        let stub = StubFS(dirs: ["/mix", "/mix/App.xcworkspace"],
                          files: ["/mix/Package.swift"],
                          listing: ["/mix": ["App.xcworkspace", "Package.swift"]])
        stub.store["/mix/.swiftpm/configuration/registries.json"] =
            "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{},\"version\":1}"
        let report = RegistryDoctor.diagnose(path: "/mix", fileSystem: stub, io: stub)
        #expect(report.items.contains { $0.severity == .ok && $0.title.contains("[SwiftPM] registries.json 발견") })
        #expect(report.items.contains {
            $0.severity == .warning && $0.title.contains("[Xcode]")
                && ($0.detail ?? "").contains("App.xcworkspace/xcshareddata/swiftpm/configuration/registries.json")
        })
    }

    @Test("url이 없는 레지스트리 항목은 오류로 진단한다(SwiftPM은 url 필수)")
    func diagnosesScopeWithoutURL() {
        // SwiftPM은 각 항목에 url을 요구(keyNotFound) → 경고가 아니라 오류(파일 로드 불가).
        let stub = packageStub(config: "{\"registries\":{\"Acme\":{\"supportsAvailability\":true}},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("url이 없습니다") })
    }

    @Test("여러 host 중 일부만 인증되면 인증 없는 host를 경고한다(R2)")
    func diagnosesPerHostAuthentication() {
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://a.example.com\"},\"Acme\":{\"url\":\"https://b.example.com\"}},\"authentication\":{\"a.example.com\":{\"type\":\"token\"}},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        // b.example.com은 인증 미선언 → 경고에 포함.
        #expect(report.items.contains { $0.severity == .warning && ($0.detail ?? "").contains("b.example.com") })
    }

    @Test("config가 존재하지만 읽을 수 없으면 '없음'이 아니라 오류로 진단한다(R4)")
    func diagnosesUnreadableConfigAsError() {
        // registries.json 경로가 디렉터리로 존재(읽기 불가) — readIfExists nil이지만 exists는 true.
        let stub = packageStub()
        stub.dirs.insert(packageConfig)   // 경로가 존재하지만 store엔 없음 → 읽기 불가
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.hasError)
        #expect(report.items.contains { $0.severity == .error && $0.title.contains("읽을 수 없습니다") })
    }
}
