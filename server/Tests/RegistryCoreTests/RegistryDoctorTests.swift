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

    @Test("인증 항목에 type이 없으면 인증으로 보지 않고 경고한다(R2-1)")
    func diagnosesAuthEntryWithoutType() {
        // host 키는 있으나 빈 객체({}) — SwiftPM은 type 없이는 Bearer 미전송 → 인증 안 된 것으로 본다(거짓 OK 금지).
        let config = "{\"registries\":{\"[default]\":{\"url\":\"https://reg.example.com\"}},\"authentication\":{\"reg.example.com\":{}},\"version\":1}"
        let stub = packageStub(config: config)
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(!report.hasError)
        #expect(report.items.contains { $0.severity == .warning && $0.title.contains("인증") && ($0.detail ?? "").contains("reg.example.com") })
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

    @Test("url이 없는 scope 항목은 비어 있음으로 경고한다(R3)")
    func diagnosesScopeWithoutURL() {
        let stub = packageStub(config: "{\"registries\":{\"Acme\":{\"supportsAvailability\":true}},\"authentication\":{},\"version\":1}")
        let report = RegistryDoctor.diagnose(path: "/pkg", fileSystem: stub, io: stub)
        #expect(report.items.contains { $0.severity == .warning && $0.title.contains("비어 있습니다") })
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
