import Foundation

/// `swiftregistry doctor`의 **순수 진단 로직**(#61). 프로젝트 경로·레지스트리 설정의 건강 상태를 사람이 읽는 항목으로
/// 진단한다. 파일 I/O는 주입(``ProjectFileSystem``·``FileSafetyIO``)받아 결정적으로 테스트한다(#56·#57·#60과 동일).
/// **자격증명 값은 절대 출력하지 않는다** — 토큰은 netrc/keychain에서 관리하며 doctor는 그 값을 읽지 않는다.

/// 진단 항목의 심각도.
public enum DiagnosticSeverity: String, Equatable, Sendable {
    case ok = "OK"
    case warning = "경고"
    case error = "오류"
}

/// 진단 한 항목.
public struct DiagnosticItem: Equatable, Sendable {
    public let severity: DiagnosticSeverity
    public let title: String
    public let detail: String?

    public init(severity: DiagnosticSeverity, title: String, detail: String? = nil) {
        self.severity = severity
        self.title = title
        self.detail = detail
    }
}

/// 진단 결과 묶음. 종료 코드는 ``hasError``로 정한다(오류 있으면 실패).
public struct DiagnosticReport: Equatable, Sendable {
    public let items: [DiagnosticItem]
    public init(items: [DiagnosticItem]) { self.items = items }

    /// 오류 항목이 하나라도 있으면 true(CLI 종료 코드 1).
    public var hasError: Bool { items.contains { $0.severity == .error } }
    /// 경고 항목이 하나라도 있으면 true(종료 코드엔 영향 없음 — 정보).
    public var hasWarning: Bool { items.contains { $0.severity == .warning } }
}

/// 레지스트리 설정·경로를 진단하는 순수 로직(#61).
public enum RegistryDoctor {
    /// 대상 경로의 프로젝트·레지스트리 설정을 진단한다. 잘못된 경로, 누락·손상된 registries.json, 레지스트리/scope 미설정,
    /// 인증 선언 여부를 항목으로 보고한다(자격증명 값 미노출).
    public static func diagnose(path: String, fileSystem: ProjectFileSystem, io: FileSafetyIO) -> DiagnosticReport {
        var items: [DiagnosticItem] = []

        // 1) 프로젝트 경로/종류.
        let detection: ProjectDetection
        do {
            detection = try ProjectDetector.detect(at: path, fileSystem: fileSystem)
        } catch let error as ProjectDetectionError {
            items.append(DiagnosticItem(severity: .error, title: "프로젝트 경로를 진단할 수 없습니다", detail: error.description))
            return DiagnosticReport(items: items)
        } catch {
            items.append(DiagnosticItem(severity: .error, title: "프로젝트 경로를 진단할 수 없습니다", detail: "\(error)"))
            return DiagnosticReport(items: items)
        }
        if detection.kind == .unknown {
            items.append(DiagnosticItem(severity: .warning, title: "프로젝트 종류를 알 수 없습니다",
                                        detail: "Package.swift·*.xcworkspace·*.xcodeproj를 찾지 못했습니다: '\(path)'."))
            return DiagnosticReport(items: items)
        }
        items.append(DiagnosticItem(severity: .ok, title: "프로젝트 종류: \(label(for: detection.kind))",
                                    detail: detection.primaryPath))

        // 2) 진단할 registries.json 위치(들). mixed root(`Package.swift`+Xcode 산출물 공존)는 detect가 SwiftPM을
        //    우선하지만 `setup xcode`는 Xcode 위치에 쓰므로(#60), 두 위치를 **모두** 진단해 깨진 Xcode 설정을 놓치지
        //    않는다(여러 위치면 [SwiftPM]/[Xcode] 접두로 구분). 위치별로 존재·파싱·스키마·URL·인증을 검사한다.
        var locations: [(label: String, path: String)] = [("SwiftPM", configurationPath(for: detection))]
        if detection.kind == .swiftPackage, let xcode = ProjectDetector.findXcodeArtifact(at: path, fileSystem: fileSystem) {
            locations.append(("Xcode", configurationPath(for: xcode)))
        } else if detection.kind != .swiftPackage {
            locations = [("Xcode", configurationPath(for: detection))]
        }
        for location in locations {
            let prefix = locations.count > 1 ? "[\(location.label)] " : ""
            diagnoseConfiguration(at: location.path, prefix: prefix, io: io, into: &items)
        }
        return DiagnosticReport(items: items)
    }

    /// 한 registries.json 위치의 존재·파싱·스키마·레지스트리 URL·인증을 진단해 ``items``에 추가한다. CI 게이트로서
    /// `setup`/모델이 **거부하는** 설정(스키마 오류·무효 URL·무효 scope 키)은 경고가 아니라 **오류**로 올린다 — 깨진
    /// 설정이 exit 0으로 통과하지 않도록. URL은 ``ConfigurationError/redact(_:)``로 가려 출력(토큰 누출 차단).
    private static func diagnoseConfiguration(at configurationPath: String, prefix: String, io: FileSafetyIO, into items: inout [DiagnosticItem]) {
        // 존재하지만 못 읽으면(권한·디렉터리 등) "없음"이 아니라 오류로 본다.
        guard let text = io.readIfExists(configurationPath) else {
            if io.exists(configurationPath) {
                items.append(DiagnosticItem(severity: .error, title: "\(prefix)registries.json을 읽을 수 없습니다",
                                            detail: "\(configurationPath) — 권한 또는 파일 형식(디렉터리 여부)을 확인하세요."))
            } else {
                items.append(DiagnosticItem(severity: .warning, title: "\(prefix)registries.json이 없습니다",
                                            detail: "\(configurationPath) — `swiftregistry setup`으로 생성하세요."))
            }
            return
        }
        let configuration: RegistriesConfiguration
        do {
            configuration = try RegistriesConfiguration.parse(Data(text.utf8))
        } catch {
            items.append(DiagnosticItem(severity: .error, title: "\(prefix)registries.json이 손상되었습니다",
                                        detail: "\(configurationPath): \(error)"))
            return
        }
        items.append(DiagnosticItem(severity: .ok, title: "\(prefix)registries.json 발견", detail: configurationPath))

        // 스키마 검사: `registries`/`authentication`이 **존재하지만 객체가 아니면**(예: `"registries": []`) 나머지
        //    도구가 쓸 수 없는 구조적 손상이므로 오류로 본다(`?? [:]`로 빈 것처럼 삼켜 통과시키지 않는다).
        for section in ["registries", "authentication"] {
            if let value = configuration.root[section], value != .null, value.objectValue == nil {
                items.append(DiagnosticItem(severity: .error, title: "\(prefix)\(section) 섹션이 객체가 아닙니다",
                                            detail: "\(configurationPath): `\(section)`는 JSON 객체여야 합니다 — `swiftregistry setup`으로 재생성하세요."))
                return
            }
        }

        // 3) 레지스트리/scope 설정. 각 항목의 scope 키 문법(SE-0292)·url 존재·**유효성**(setup과 동일 규칙)을 검사하고,
        //    표시 URL은 **가린다**. setup/모델이 거부하는 값(무효 scope 키·무효 URL)은 오류로 올린다. 유효 host만 인증 점검에 쓴다.
        let registries = configuration.root["registries"]?.objectValue ?? [:]
        var validHosts: [String] = []
        if registries.isEmpty {
            items.append(DiagnosticItem(severity: .warning, title: "\(prefix)레지스트리가 설정되지 않았습니다",
                                        detail: "기본·scope 레지스트리가 없어 SwiftPM이 소스 컨트롤(GitHub 등)로 fallback합니다 — `swiftregistry setup`."))
        } else {
            for key in registries.keys.sorted() {
                let isDefault = key == RegistriesConfiguration.defaultScopeKey
                let label = isDefault ? "기본 레지스트리" : "scope '\(key)' 레지스트리"
                // 비-기본 키는 SE-0292 scope 문법을 검증한다 — 모델(`setRegistry`)이 거부하는 키는 오류로 surface.
                if !isDefault, (try? RegistriesConfiguration.scopeKey(key)) == nil {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)scope 키 '\(key)'가 유효하지 않습니다",
                                                detail: "SE-0292 scope 문법 위반 — `swiftregistry setup --scope`가 거부하는 매핑입니다."))
                    continue
                }
                guard let rawURL = registries[key]?["url"]?.stringValue, !rawURL.isEmpty else {
                    items.append(DiagnosticItem(severity: .warning, title: "\(prefix)\(label) 매핑이 비어 있습니다",
                                                detail: "url이 없어 SwiftPM이 사용할 수 없습니다."))
                    continue
                }
                if let validated = try? RegistriesConfiguration.validateRegistryURL(rawURL) {
                    items.append(DiagnosticItem(severity: .ok, title: "\(prefix)\(label)", detail: ConfigurationError.redact(validated)))
                    if let host = URL(string: validated)?.host { validHosts.append(host) }
                } else {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)\(label) URL이 유효하지 않습니다",
                                                detail: "\(ConfigurationError.redact(rawURL)) — 절대 https origin이어야 합니다(setup이 거부하는 값입니다)."))
                }
            }
        }

        // 4) 인증 선언 여부(값 미노출). host 키가 있어도 **`type`이 비어 있으면 인증으로 보지 않는다** — SwiftPM은
        //    `authentication.<host>.type`(예: "token") 없이는 Bearer를 보내지 않아 비공개 레지스트리가 401로 실패하므로,
        //    `{}` 같은 빈 항목을 OK로 오인하면 안 된다. 토큰 값 자체는 netrc/keychain 소관이라 doctor는 읽지 않는다.
        let authentication = configuration.root["authentication"]?.objectValue ?? [:]
        let unauthenticated = validHosts.filter { host in
            guard let type = authentication[host]?["type"]?.stringValue else { return true }
            return type.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let unauthenticatedSorted = Set(unauthenticated).sorted()
        if validHosts.isEmpty {
            // 유효한 레지스트리 없음 — 위에서 이미 경고함.
        } else if unauthenticatedSorted.isEmpty {
            items.append(DiagnosticItem(severity: .ok, title: "\(prefix)레지스트리 인증 선언됨",
                                        detail: "모든 레지스트리 host에 인증(type 포함)이 선언됨 — 토큰 값은 netrc/keychain에서 관리하며 doctor는 값을 확인하지 않습니다."))
        } else {
            items.append(DiagnosticItem(severity: .warning, title: "\(prefix)일부 레지스트리에 인증이 선언되지 않았습니다",
                                        detail: "\(unauthenticatedSorted.joined(separator: ", ")) — 비공개 레지스트리면 `swiftregistry login`(authentication.<host>.type=\"token\" 필요; 토큰은 netrc/keychain에 저장, 이 파일엔 미기록)."))
        }
    }

    /// 프로젝트 종류에 맞는 registries.json 경로(#60 헬퍼 재사용).
    static func configurationPath(for detection: ProjectDetection) -> String {
        switch detection.kind {
        case .swiftPackage:
            return RegistrySetup.configurationPath(root: detection.root)
        case .xcodeWorkspace, .xcodeProjectOnly:
            return RegistrySetup.xcodeConfigurationPath(artifactPath: detection.primaryPath ?? detection.root, kind: detection.kind)
        case .unknown:
            return RegistrySetup.configurationPath(root: detection.root)   // 방어(여기로 오지 않음)
        }
    }

    private static func label(for kind: ProjectKind) -> String {
        switch kind {
        case .swiftPackage: return "SwiftPM 패키지"
        case .xcodeWorkspace: return "Xcode workspace"
        case .xcodeProjectOnly: return "Xcode 프로젝트(xcodeproj)"
        case .unknown: return "알 수 없음"
        }
    }
}
