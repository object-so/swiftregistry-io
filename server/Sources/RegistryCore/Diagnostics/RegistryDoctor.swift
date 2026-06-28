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

        // 2) registries.json 위치 + 존재 + 파싱. 존재하지만 못 읽으면(권한·디렉터리 등) "없음"이 아니라 오류로 본다.
        let configurationPath = configurationPath(for: detection)
        guard let text = io.readIfExists(configurationPath) else {
            if io.exists(configurationPath) {
                items.append(DiagnosticItem(severity: .error, title: "registries.json을 읽을 수 없습니다",
                                            detail: "\(configurationPath) — 권한 또는 파일 형식(디렉터리 여부)을 확인하세요."))
            } else {
                items.append(DiagnosticItem(severity: .warning, title: "registries.json이 없습니다",
                                            detail: "\(configurationPath) — `swiftregistry setup`으로 생성하세요."))
            }
            return DiagnosticReport(items: items)
        }
        let configuration: RegistriesConfiguration
        do {
            configuration = try RegistriesConfiguration.parse(Data(text.utf8))
        } catch {
            items.append(DiagnosticItem(severity: .error, title: "registries.json이 손상되었습니다",
                                        detail: "\(configurationPath): \(error)"))
            return DiagnosticReport(items: items)
        }
        items.append(DiagnosticItem(severity: .ok, title: "registries.json 발견", detail: configurationPath))

        // 3) 레지스트리/scope 설정 여부. 각 항목의 url 존재·**유효성**(setup과 동일 규칙)을 검사하고, 표시 URL은 **가린다**
        //    (손편집된 config의 userinfo·토큰이 doctor 출력/CI 로그로 새지 않도록). 유효한 host만 모아 인증 점검에 쓴다.
        let registries = configuration.root["registries"]?.objectValue ?? [:]
        var validHosts: [String] = []
        if registries.isEmpty {
            items.append(DiagnosticItem(severity: .warning, title: "레지스트리가 설정되지 않았습니다",
                                        detail: "기본·scope 레지스트리가 없어 SwiftPM이 소스 컨트롤(GitHub 등)로 fallback합니다 — `swiftregistry setup`."))
        } else {
            for key in registries.keys.sorted() {
                let label = key == RegistriesConfiguration.defaultScopeKey ? "기본 레지스트리" : "scope '\(key)' 레지스트리"
                guard let rawURL = registries[key]?["url"]?.stringValue, !rawURL.isEmpty else {
                    items.append(DiagnosticItem(severity: .warning, title: "\(label) 매핑이 비어 있습니다",
                                                detail: "url이 없어 SwiftPM이 사용할 수 없습니다."))
                    continue
                }
                if let validated = try? RegistriesConfiguration.validateRegistryURL(rawURL) {
                    items.append(DiagnosticItem(severity: .ok, title: label, detail: ConfigurationError.redact(validated)))
                    if let host = URL(string: validated)?.host { validHosts.append(host) }
                } else {
                    items.append(DiagnosticItem(severity: .warning, title: "\(label) URL이 유효하지 않습니다",
                                                detail: "\(ConfigurationError.redact(rawURL)) — 절대 https origin이어야 합니다(`swiftregistry setup`)."))
                }
            }
        }

        // 4) 인증 선언 여부(값 미노출). **모든** 레지스트리 host를 검사해 인증이 빠진 host를 경고한다(일부만 선언돼도
        //    나머지가 resolution에서 실패하므로). 토큰 값 자체는 netrc/keychain에서 관리하므로 doctor는 읽지 않는다.
        let authentication = configuration.root["authentication"]?.objectValue ?? [:]
        let unauthenticated = Set(validHosts).subtracting(authentication.keys).sorted()
        if validHosts.isEmpty {
            // 유효한 레지스트리 없음 — 위에서 이미 경고함.
        } else if unauthenticated.isEmpty {
            items.append(DiagnosticItem(severity: .ok, title: "레지스트리 인증 선언됨",
                                        detail: "모든 레지스트리 host에 인증이 선언됨(토큰 값은 netrc/keychain — doctor는 값을 확인하지 않습니다)."))
        } else {
            items.append(DiagnosticItem(severity: .warning, title: "일부 레지스트리에 인증이 선언되지 않았습니다",
                                        detail: "\(unauthenticated.joined(separator: ", ")) — 비공개 레지스트리면 `swiftregistry login`(토큰은 netrc/keychain에 저장, 이 파일엔 미기록)."))
        }

        return DiagnosticReport(items: items)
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
