import Foundation

/// SwiftPM 패키지에 레지스트리를 설정하는 **순수 계획 로직**(#59). CLI(`swiftregistry setup package`)는 이 계획을
/// 만들어 `--dry-run`이면 요약만 출력하고, 아니면 ``FileSafety/apply(_:io:)``로 적용한다.
///
/// 순수 로직이라 ``RegistryCore``에 둔다(파일 I/O는 ``FileSafetyIO`` 주입 — 결정적 단위 테스트, #56·#57·#58과 동일).
/// registries.json은 **비파괴 머지**(기존 미지 키 보존)하고, 안전장치(백업·원자적 쓰기)는 ``FileSafety``가 담당한다.
public enum RegistrySetup {
    /// 설정 계획: registries.json 쓰기 계획 + 사람이 읽는 적용 요약.
    public struct Plan: Equatable, Sendable {
        /// registries.json 쓰기 계획(action/백업/diff 포함).
        public let registries: FileWritePlan
        /// 적용 요약(생성/머지·백업·설정한 레지스트리·남은 수동 조치) — 명령 출력으로 표준화.
        public let summary: [String]

        public init(registries: FileWritePlan, summary: [String]) {
            self.registries = registries
            self.summary = summary
        }
    }

    /// SwiftPM 패키지(`root`)에 레지스트리를 설정하는 계획을 만든다(디스크 미변경). registries.json은
    /// `<root>/.swiftpm/configuration/registries.json`. 기존 파일은 비파괴로 머지한다(미지 키 보존).
    /// `scopes`가 비면 기본(`[default]`) 레지스트리를, 있으면 각 scope를 `registryURL`로 매핑한다.
    ///
    /// 토큰 등 자격증명은 이 파일(커밋·공유 대상)에 절대 기록하지 않는다 — netrc/keychain으로만 다룬다(SKILL 안전 제약).
    public static func planPackage(
        root: String, registryURL: String, scopes: [String] = [], now: Date, io: FileSafetyIO
    ) throws -> Plan {
        try plan(configurationPath: configurationPath(root: root),
                 registryURL: registryURL, scopes: scopes, now: now, io: io)
    }

    /// Xcode 프로젝트(workspace/xcodeproj-only)에 레지스트리를 설정하는 계획. registries.json은 **Xcode가 읽는 위치**
    /// (`<…>.xcworkspace/xcshareddata/swiftpm/configuration/` 또는 `<…>.xcodeproj/project.xcworkspace/xcshareddata/
    /// swiftpm/configuration/`)에 둔다 — SwiftPM 패키지의 `.swiftpm/configuration`과 다르다(Xcode는 그곳을 읽지 않음).
    public static func planXcode(
        artifactPath: String, kind: ProjectKind, registryURL: String, scopes: [String] = [], now: Date, io: FileSafetyIO
    ) throws -> Plan {
        try plan(configurationPath: xcodeConfigurationPath(artifactPath: artifactPath, kind: kind),
                 registryURL: registryURL, scopes: scopes, now: now, io: io)
    }

    private static func plan(
        configurationPath path: String, registryURL: String, scopes: [String], now: Date, io: FileSafetyIO
    ) throws -> Plan {
        var configuration = try existingConfiguration(at: path, io: io)
        if scopes.isEmpty {
            try configuration.setRegistry(scope: nil, url: registryURL)
        } else {
            for scope in scopes {
                try configuration.setRegistry(scope: scope, url: registryURL)
            }
        }
        let contents = String(decoding: try configuration.serialized(), as: UTF8.self)
        let writePlan = try FileSafety.plan(path: path, newContents: contents, now: now, io: io)
        return Plan(registries: writePlan, summary: summaryLines(for: writePlan, registryURL: registryURL, scopes: scopes))
    }

    /// SwiftPM 프로젝트의 레지스트리 설정 파일 경로(`<root>/.swiftpm/configuration/registries.json`).
    public static func configurationPath(root: String) -> String {
        (root as NSString).appendingPathComponent(".swiftpm/configuration/registries.json")
    }

    /// Xcode가 읽는 레지스트리 설정 파일 경로. workspace는 `<…>.xcworkspace/xcshareddata/swiftpm/configuration/…`,
    /// xcodeproj-only는 그 안의 `project.xcworkspace/xcshareddata/swiftpm/configuration/…`(Xcode·Tuist 동작 기준).
    public static func xcodeConfigurationPath(artifactPath: String, kind: ProjectKind) -> String {
        let sharedDataRoot: String
        switch kind {
        case .xcodeWorkspace:
            sharedDataRoot = artifactPath                                                  // <App.xcworkspace>
        case .xcodeProjectOnly:
            sharedDataRoot = (artifactPath as NSString).appendingPathComponent("project.xcworkspace")  // <App.xcodeproj>/project.xcworkspace
        case .swiftPackage, .unknown:
            sharedDataRoot = artifactPath                                                  // 방어(여기로 오지 않음)
        }
        return (sharedDataRoot as NSString).appendingPathComponent("xcshareddata/swiftpm/configuration/registries.json")
    }

    /// Xcode 프로젝트 설정에 덧붙이는 안내(#60). registries.json 위치는 SwiftPM과 동일(`<root>/.swiftpm/configuration`)
    /// 이지만, Xcode는 **캐시된 Package.resolved** 때문에 변경이 즉시 반영되지 않을 수 있다 — resolve-test(#63)로 확인하게
    /// 안내한다. workspace는 포함된 여러 project에 동일 설정이 적용됨을 덧붙인다.
    public static func xcodeNotes(kind: ProjectKind) -> [String] {
        var notes = ["Xcode는 캐시된 Package.resolved 때문에 변경이 즉시 반영되지 않을 수 있습니다 — `swiftregistry resolve-test`(#63)로 확인하세요."]
        switch kind {
        case .xcodeWorkspace:
            notes.append("workspace에 포함된 여러 project가 있으면 동일 레지스트리 설정이 함께 적용됩니다.")
        case .xcodeProjectOnly:
            notes.append("workspace 없이 .xcodeproj만 있는 프로젝트입니다 — 필요하면 workspace로 열어 패키지 의존성을 관리하세요.")
        case .swiftPackage, .unknown:
            break
        }
        return notes
    }

    private static func existingConfiguration(at path: String, io: FileSafetyIO) throws -> RegistriesConfiguration {
        guard let text = io.readIfExists(path) else { return RegistriesConfiguration() }
        return try RegistriesConfiguration.parse(Data(text.utf8))
    }

    private static func summaryLines(for plan: FileWritePlan, registryURL: String, scopes: [String]) -> [String] {
        var lines: [String] = []
        switch plan.action {
        case .create:  lines.append("registries.json 생성: \(plan.path)")
        case .update:  lines.append("registries.json 갱신(비파괴 머지): \(plan.path)")
        case .unchanged: lines.append("registries.json 변경 없음(이미 설정됨): \(plan.path)")
        }
        if let backup = plan.backupPath {
            lines.append("기존 파일 백업: \(backup)")
        }
        if scopes.isEmpty {
            lines.append("기본 레지스트리(default) → \(registryURL)")
        } else {
            for scope in scopes { lines.append("scope '\(scope)' → \(registryURL)") }
        }
        lines.append("토큰은 이 파일에 기록되지 않습니다 — `swiftregistry login`(netrc/keychain)으로 인증하세요.")
        return lines
    }
}
