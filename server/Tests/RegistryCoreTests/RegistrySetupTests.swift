import Foundation
import Testing
@testable import RegistryCore

/// `setup package` 계획 로직(#59) — stub FS로 registries.json 생성/비파괴 머지/멱등/토큰 비기록을 결정적 검증.
@Suite("레지스트리 setup 계획")
struct RegistrySetupTests {
    /// 읽기 위주 인메모리 IO(plan은 디스크를 바꾸지 않으므로 쓰기/락은 no-op).
    private struct StubIO: FileSafetyIO {
        var store: [String: String] = [:]
        func readIfExists(_ path: String) -> String? { store[path] }
        func exists(_ path: String) -> Bool { store[path] != nil }
        func isSymlink(_ path: String) -> Bool { false }
        func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws {}
        func copy(from source: String, to destination: String) throws {}
        func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T { try body() }
    }

    private let epoch = Date(timeIntervalSince1970: 0)
    private let configPath = "/pkg/.swiftpm/configuration/registries.json"

    @Test("새 패키지에 기본 레지스트리 생성 계획을 만든다")
    func planCreatesDefaultRegistry() throws {
        let plan = try RegistrySetup.planPackage(root: "/pkg", registryURL: "https://reg.example.com", now: epoch, io: StubIO())
        #expect(plan.registries.action == .create)
        #expect(plan.registries.path == configPath)
        let config = try RegistriesConfiguration.parse(Data(plan.registries.newContents.utf8))
        #expect(config.registryURL(scope: nil) == "https://reg.example.com")
        #expect(plan.summary.contains { $0.contains("생성") })
        #expect(plan.summary.contains { $0.contains("기본 레지스트리") })
    }

    @Test("scope를 지정하면 각 scope를 레지스트리에 매핑한다(기본은 미설정)")
    func planMapsScopes() throws {
        let plan = try RegistrySetup.planPackage(root: "/pkg", registryURL: "https://reg.example.com",
                                                 scopes: ["Acme", "Foo"], now: epoch, io: StubIO())
        let config = try RegistriesConfiguration.parse(Data(plan.registries.newContents.utf8))
        #expect(config.registryURL(scope: "Acme") == "https://reg.example.com")
        #expect(config.registryURL(scope: "Foo") == "https://reg.example.com")
        #expect(config.registryURL(scope: nil) == nil, "scope 지정 시 기본은 설정하지 않음")
    }

    @Test("기존 config를 비파괴로 머지한다(미지 키 보존)")
    func planMergesNonDestructively() throws {
        var io = StubIO()
        io.store[configPath] = "{\"registries\":{},\"futureKey\":42,\"version\":1}"
        let plan = try RegistrySetup.planPackage(root: "/pkg", registryURL: "https://reg.example.com", now: epoch, io: io)
        #expect(plan.registries.action == .update)
        let config = try RegistriesConfiguration.parse(Data(plan.registries.newContents.utf8))
        #expect(config.root["futureKey"]?.intValue == 42, "미지 최상위 키 보존")
        #expect(config.registryURL(scope: nil) == "https://reg.example.com")
    }

    @Test("동일 설정이면 unchanged(멱등)")
    func planIsIdempotent() throws {
        var io = StubIO()
        let first = try RegistrySetup.planPackage(root: "/pkg", registryURL: "https://reg.example.com", now: epoch, io: io)
        io.store[first.registries.path] = first.registries.newContents   // 1차 적용했다고 가정
        let second = try RegistrySetup.planPackage(root: "/pkg", registryURL: "https://reg.example.com", now: epoch, io: io)
        #expect(second.registries.action == .unchanged)
    }

    @Test("토큰을 파일에 기록하지 않고 인증 안내를 요약에 넣는다")
    func planDoesNotWriteTokens() throws {
        let plan = try RegistrySetup.planPackage(root: "/pkg", registryURL: "https://reg.example.com", now: epoch, io: StubIO())
        let lowercased = plan.registries.newContents.lowercased()
        #expect(!lowercased.contains("token"))
        #expect(!lowercased.contains("password"))
        #expect(plan.summary.contains { $0.contains("login") }, "netrc/keychain 인증 안내 포함")
    }

    @Test("잘못된 레지스트리 URL은 거부된다")
    func planRejectsInvalidURL() {
        #expect(throws: ConfigurationError.self) {
            _ = try RegistrySetup.planPackage(root: "/pkg", registryURL: "http://insecure", now: epoch, io: StubIO())
        }
    }

    @Test("Xcode 설정은 Xcode가 읽는 위치에 쓴다(workspace는 xcshareddata, xcodeproj는 project.xcworkspace 안)")
    func planXcodeTargetsXcodeConfigDirectory() throws {
        let workspace = try RegistrySetup.planXcode(artifactPath: "/repo/App.xcworkspace", kind: .xcodeWorkspace,
                                                    registryURL: "https://reg.example.com", now: epoch, io: StubIO())
        #expect(workspace.registries.path == "/repo/App.xcworkspace/xcshareddata/swiftpm/configuration/registries.json")
        #expect(try RegistriesConfiguration.parse(Data(workspace.registries.newContents.utf8)).registryURL(scope: nil) == "https://reg.example.com")

        let project = try RegistrySetup.planXcode(artifactPath: "/repo/App.xcodeproj", kind: .xcodeProjectOnly,
                                                  registryURL: "https://reg.example.com", now: epoch, io: StubIO())
        #expect(project.registries.path == "/repo/App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/configuration/registries.json")
    }

    @Test("Xcode 안내는 캐시된 Package.resolved 경고와 종류별 안내를 포함한다")
    func xcodeNotesIncludeResolvedWarning() {
        let workspace = RegistrySetup.xcodeNotes(kind: .xcodeWorkspace)
        #expect(workspace.contains { $0.contains("Package.resolved") })
        #expect(workspace.contains { $0.contains("resolve-test") })
        #expect(workspace.contains { $0.contains("workspace") })

        let project = RegistrySetup.xcodeNotes(kind: .xcodeProjectOnly)
        #expect(project.contains { $0.contains("Package.resolved") })
        #expect(project.contains { $0.contains(".xcodeproj") })

        // 비-Xcode 종류엔 종류별 추가 안내가 없다(캐시 경고만).
        #expect(RegistrySetup.xcodeNotes(kind: .swiftPackage).count == 1)
    }
}
