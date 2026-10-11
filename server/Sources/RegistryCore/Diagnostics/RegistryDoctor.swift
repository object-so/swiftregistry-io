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
    public let jfrogURLs: [String]
    public init(items: [DiagnosticItem], jfrogURLs: [String] = []) {
        self.items = items
        self.jfrogURLs = jfrogURLs
    }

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
        var jfrogURLs: [String] = []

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
        // mixed root 탐색은 입력 `path`가 아니라 탐지된 `root`로 한다 — `--path Package.swift`(파일 직접 지정)처럼
        // path가 산출물 파일이면 findXcodeArtifact가 sibling workspace를 못 찾기 때문(root는 항상 디렉터리).
        // 🔴 Xcode 산출물은 **전부** 진단한다(`analyze`·`mirror check` 와 같은 열거). 첫 번째 하나만 보면 같은 디렉터리의
        // 다른 워크스페이스·프로젝트의 깨진 설정이나 JFrog 레지스트리가 리포트와 연결 점검에서 빠진다. 워크스페이스가
        // 멤버로 참조하는 프로젝트는 제외한다(설정은 워크스페이스가 소유한다).
        let locations: [(label: String, path: String)]
        if let resolved = try? resolvedAnalysisLocations(at: path, fileSystem: fileSystem, io: io), !resolved.isEmpty {
            locations = resolved.map { ($0.label, configurationPath(for: $0.detection)) }
        } else {
            locations = [(detection.kind == .swiftPackage ? "SwiftPM" : "Xcode", configurationPath(for: detection))]
        }
        for location in locations {
            let prefix = locations.count > 1 ? "[\(location.label)] " : ""
            diagnoseConfiguration(at: location.path, prefix: prefix, io: io, into: &items, jfrogURLs: &jfrogURLs)
        }
        return DiagnosticReport(items: items, jfrogURLs: jfrogURLs)
    }

    /// mirrors.json 자체의 진단: SwiftPM 이 거부하는 형태면 오류, 미러 대상이 공개 소스 호스트면 경고.
    static func diagnoseMirrorsFile(besideConfiguration configurationPath: String, prefix: String, io: FileSafetyIO,
                                    into items: inout [DiagnosticItem]) {
        let mirrorsPath = (configurationPath as NSString).deletingLastPathComponent + "/mirrors.json"
        let report = MirrorSetup.doctor(path: mirrorsPath, io: io)
        // 조용히 넘기면 미러가 적용되지 않아 원격 호스트로 직접 나가는데도 doctor 는 초록으로 끝난다.
        if !report.isHealthy {
            items.append(DiagnosticItem(severity: .error, title: "\(prefix)mirrors.json에 문제가 있습니다(\(report.status.rawValue))",
                detail: report.issues.isEmpty ? mirrorsPath : report.issues.joined(separator: " / ")))
        }
        guard let text = io.readIfExists(mirrorsPath), let mirrors = try? MirrorsConfiguration.parse(Data(text.utf8)) else { return }
        for (index, mapping) in mirrors.mappings.enumerated() {
            let host = URLComponents(string: mapping.mirror)?.host ?? (try? RepositoryURL(mapping.mirror))?.host
            if let host, PublicSourceHosts.standard.contains(host) {
                items.append(DiagnosticItem(severity: .warning, title: "\(prefix)미러 대상이 공개 소스 호스트를 가리킵니다",
                    detail: "매핑 #\(index + 1) — 외부 호스트 fallback 여부를 확인하세요."))
            }
        }
    }
    /// 한 registries.json 위치의 존재·파싱·스키마·레지스트리 URL·인증을 진단해 ``items``에 추가한다. CI 게이트로서
    /// `setup`/모델이 **거부하는** 설정(스키마 오류·무효 URL·무효 scope 키)은 경고가 아니라 **오류**로 올린다 — 깨진
    /// 설정이 exit 0으로 통과하지 않도록. URL은 ``ConfigurationError/redact(_:)``로 가려 출력(토큰 누출 차단).
    /// ``JFrogSetup``도 병합 전에 기존 파일을 이 진단으로 점검한다(같은 «SwiftPM 이 읽을 수 있는가» 기준을 두 벌 두지 않는다).
    /// - Parameter includeMirrors: 같은 디렉터리의 `mirrors.json` 까지 진단할지. `doctor` 는 본다. registries.json 만
    ///   갱신하는 호출자(``JFrogSetup``)는 보지 않는다 — 읽지도 고치지도 않을 파일의 문제로 그 작업을 막지 않는다.
    static func diagnoseConfiguration(at configurationPath: String, prefix: String, io: FileSafetyIO, into items: inout [DiagnosticItem],
                                      jfrogURLs: inout [String], includeMirrors: Bool = true) {
        // mirrors.json 자체의 진단(SwiftPM 이 거부하는 형태·공개 호스트 대상)은 registries.json 과 독립이다. 이 함수가
        // 어디서 끝나든(registries.json 이 없거나 깨졌어도) 실행되게 `defer` 로 건다.
        defer { if includeMirrors { diagnoseMirrorsFile(besideConfiguration: configurationPath, prefix: prefix, io: io, into: &items) } }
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

        // 스키마 검증 = **SwiftPM 로드 가능성**. SwiftPM `RegistryConfiguration` 디코딩 규칙(상위 키 5개가 전부:
        // version·registries·authentication·security·replaceScmWithRegistry; 미지 키는 Codable이 무시)을 그대로 따른다
        // (검증: upstream RegistryConfiguration.swift 소스). 위반은 파일이 통째로 로드 불가이므로 경고가 아니라 **오류**.
        // ① version: 필수. SwiftPM은 JSON 수치를 Int로 decode하므로 `1`·`1.0`·`1e0`을 모두 1로 받는다 — lexeme 철자가
        //    아니라 **수치값**으로 비교(`1.0`을 거짓 오류로 막지 않도록). 누락/2/비정수면 로드 실패.
        guard let versionNumber = configuration.root["version"]?.doubleValue,
              versionNumber == Double(RegistriesConfiguration.currentVersion) else {
            items.append(DiagnosticItem(severity: .error, title: "\(prefix)version 필드가 유효하지 않습니다",
                                        detail: "SwiftPM은 version=\(RegistriesConfiguration.currentVersion)인 registries.json만 읽습니다 — 누락·다른 값·비정수면 로드에 실패합니다."))
            return
        }
        // ② registries: 필수·객체(누락/null/비객체 → decode 실패). 빈 객체({})는 유효(레지스트리 미설정).
        guard let registriesValue = configuration.root["registries"], registriesValue != .null else {
            items.append(DiagnosticItem(severity: .error, title: "\(prefix)registries 섹션이 없습니다",
                                        detail: "SwiftPM은 `registries` 키를 요구합니다(누락·null이면 로드 실패) — `swiftregistry setup`으로 생성하세요."))
            return
        }
        guard let registries = registriesValue.objectValue else {
            items.append(DiagnosticItem(severity: .error, title: "\(prefix)registries 섹션이 객체가 아닙니다",
                                        detail: "\(configurationPath): `registries`는 JSON 객체여야 합니다 — `swiftregistry setup`으로 재생성하세요."))
            return
        }
        // ③ authentication: 선택(없으면 빈). 있으면 객체여야 하고, **각 항목은 type∈{token,basic} 객체**여야 한다 —
        //    비객체·type 누락/무효는 SwiftPM이 파일 전체 decode에 실패하므로 오류. (host 키 자체는 SwiftPM decode 시 미검증.)
        let authenticationValue = configuration.root["authentication"]
        if let authenticationValue, authenticationValue != .null, authenticationValue.objectValue == nil {
            items.append(DiagnosticItem(severity: .error, title: "\(prefix)authentication 섹션이 객체가 아닙니다",
                                        detail: "\(configurationPath): `authentication`는 JSON 객체여야 합니다 — `swiftregistry setup`으로 재생성하세요."))
            return
        }
        let authentication = authenticationValue?.objectValue ?? [:]
        for host in authentication.keys.sorted() {
            guard let entry = authentication[host]?.objectValue else {
                items.append(DiagnosticItem(severity: .error, title: "\(prefix)authentication '\(host)' 항목이 객체가 아닙니다",
                                            detail: "SwiftPM은 인증 항목으로 {\"type\": \"token\"} 객체를 기대합니다 — 문자열 등이면 파일 로드 실패."))
                return
            }
            guard let type = entry["type"]?.stringValue, type == "token" || type == "basic" else {
                items.append(DiagnosticItem(severity: .error, title: "\(prefix)authentication '\(host)'의 type이 유효하지 않습니다",
                                            detail: "type은 \"token\" 또는 \"basic\"이어야 합니다 — 누락·기타 값이면 SwiftPM 로드 실패(토큰 값은 netrc/keychain)."))
                return
            }
            // loginAPIPath(선택)는 문자열이어야 — 숫자/배열 등이면 SwiftPM이 String으로 decode하다 실패한다.
            if let loginPath = entry["loginAPIPath"], loginPath != .null, loginPath.stringValue == nil {
                items.append(DiagnosticItem(severity: .error, title: "\(prefix)authentication '\(host)'의 loginAPIPath가 문자열이 아닙니다",
                                            detail: "loginAPIPath는 문자열이어야 합니다 — 다른 타입이면 SwiftPM 파일 로드 실패."))
                return
            }
        }
        // ③b 선택 상위 필드: `security`(struct), `replaceScmWithRegistry`(Bool). `security`는 SwiftPM 디코더와 **동일
        //    범위**로 검증한다(알려진 키 타입만; 미지 키는 SwiftPM Codable이 무시하므로 검사 안 함 — R7-2). 위반은 오류.
        if let security = configuration.root["security"], security != .null {
            guard let securityObject = security.objectValue else {
                items.append(DiagnosticItem(severity: .error, title: "\(prefix)security 필드가 객체가 아닙니다",
                                            detail: "\(configurationPath): `security`는 JSON 객체여야 합니다 — 다른 타입이면 SwiftPM 로드 실패."))
                return
            }
            if let error = securitySchemaError(securityObject, prefix: prefix) { items.append(error); return }
            // 알려진 키의 타입(nested 포함)은 검증했으나, 서명 정책의 **enum 값**(onUnsigned 등)·packageOverrides 식별자
            // 키 문법은 SwiftPM 버전별 스키마라 doctor가 재구현하지 않는다(ponytail). 비어있지 않으면 미검증을 경고로 알린다.
            if !securityObject.isEmpty {
                items.append(DiagnosticItem(severity: .warning, title: "\(prefix)security 서명 정책의 enum 값은 doctor가 검증하지 않습니다",
                                            detail: "타입은 확인했으나 onUnsigned 등 enum 값은 미검증입니다 — `swift package` 명령으로 확인하세요."))
            }
        }
        if let replace = configuration.root["replaceScmWithRegistry"], replace != .null, !isBool(replace) {
            items.append(DiagnosticItem(severity: .error, title: "\(prefix)replaceScmWithRegistry가 불리언이 아닙니다",
                                        detail: "\(configurationPath): `replaceScmWithRegistry`는 true/false여야 합니다 — 다른 타입이면 SwiftPM 로드 실패."))
            return
        }

        // ④ 레지스트리/scope 매핑. 각 비-기본 키는 **raw**(트리밍 없이) SE-0292 scope여야 하고, 각 값은 `url`을 가진
        //    객체여야 하며(누락·비객체 → 로드 실패), url은 절대 https origin이어야 한다(setup 규칙). 표시 URL은 가린다.
        //    유효 항목은 SwiftPM과 동일한 **인증 키**(소문자 host[:port])로 모아 인증 점검에 쓴다.
        var validAuthKeys: [String] = []
        if registries.isEmpty {
            items.append(DiagnosticItem(severity: .warning, title: "\(prefix)레지스트리가 설정되지 않았습니다",
                                        detail: "기본·scope 레지스트리가 없어 SwiftPM이 소스 컨트롤(GitHub 등)로 fallback합니다 — `swiftregistry setup`."))
        } else {
            // case-insensitive 중복 비-기본 scope 키(예: `Acme`/`acme`)는 SE-0292 scope가 대소문자 무관이라 SwiftPM이
            // 하나만 적용한다 → 모호. 둘 다 OK로 보고하지 않고 경고로 surface한다(출력과 실제 적용이 달라질 수 있으므로).
            let nonDefaultKeys = registries.keys.filter { $0 != RegistriesConfiguration.defaultScopeKey }
            for (_, group) in Dictionary(grouping: nonDefaultKeys, by: { $0.lowercased() }).sorted(by: { $0.key < $1.key }) where group.count > 1 {
                items.append(DiagnosticItem(severity: .warning, title: "\(prefix)대소문자만 다른 중복 scope 키가 있습니다",
                                            detail: "\(group.sorted().joined(separator: ", ")) — SE-0292 scope는 대소문자 무관이라 SwiftPM이 하나만 적용합니다(모호). 하나로 합치세요."))
            }
            for key in registries.keys.sorted() {
                let isDefault = key == RegistriesConfiguration.defaultScopeKey
                let label = isDefault ? "기본 레지스트리" : "scope '\(key)' 레지스트리"
                // 비-기본 키는 **raw**(트리밍 없이) SE-0292 문법을 검증 — SwiftPM은 JSON 키 원문을 검증하므로 ` Acme `처럼
                // 공백 포함 키는 거부된다(모델 `Scope`/`setRegistry`와 동일 규칙).
                if !isDefault, (try? Scope(key)) == nil {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)scope 키 '\(key)'가 유효하지 않습니다",
                                                detail: "SE-0292 scope 문법 위반(공백·허용되지 않는 문자 등) — SwiftPM/`setup`이 거부하는 키입니다."))
                    continue
                }
                // `[default]`는 SwiftPM이 decodeIfPresent로 읽으므로 `null`은 "기본 레지스트리 없음"(유효)이다 — 오류가
                // 아니라 부재로 본다(R7-4). 비-기본 키의 null은 decode(Registry.self)가 실패하므로 아래 객체 검사에서 오류.
                if isDefault, registries[key] == .null { continue }
                guard let entry = registries[key]?.objectValue else {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)\(label) 항목이 객체가 아닙니다",
                                                detail: "SwiftPM은 {\"url\": …} 객체를 기대합니다 — 문자열 등이면 파일 로드 실패."))
                    continue
                }
                guard let rawURL = entry["url"]?.stringValue, !rawURL.isEmpty else {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)\(label)에 url이 없습니다",
                                                detail: "SwiftPM은 각 레지스트리 항목에 url을 요구합니다 — 누락이면 파일 로드 실패."))
                    continue
                }
                // url에 앞뒤 공백이 있으면 SwiftPM의 `URL(string:)` decode가 실패한다(공백은 유효한 URL 문자가 아님) →
                // validateRegistryURL이 trim하기 **전에** raw로 검사해 오류로 잡는다(R8-2).
                if rawURL != rawURL.trimmingCharacters(in: .whitespacesAndNewlines) {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)\(label) URL에 앞뒤 공백이 있습니다",
                                                detail: "\(ConfigurationError.redact(rawURL.trimmingCharacters(in: .whitespacesAndNewlines))) — SwiftPM은 공백이 포함된 URL을 로드하지 못합니다(공백 제거)."))
                    continue
                }
                // supportsAvailability(선택)는 불리언이어야 — 문자열 등이면 SwiftPM이 Bool로 decode하다 실패한다.
                if let availability = entry["supportsAvailability"], availability != .null, !isBool(availability) {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)\(label)의 supportsAvailability가 불리언이 아닙니다",
                                                detail: "SwiftPM은 supportsAvailability를 true/false로 읽습니다 — 다른 타입이면 파일 로드 실패."))
                    continue
                }
                if let validated = try? RegistriesConfiguration.validateRegistryURL(rawURL) {
                    let backend = RegistryBackend.identify(validated)
                    // 기존 레지스트리 항목은 그대로 유지하고 백엔드 정보를 별도 항목으로 추가한다.
                    let authKey = authenticationKey(for: validated)
                    // SwiftPM 은 정규화한(소문자) 키로 **정확히** 조회한다. 대소문자만 다른 키(`PACKAGES.EXAMPLE.COM`)는
                    // SwiftPM 이 찾지 못하므로 «선언됨»으로 보고하지 않는다(아래 인증 요약과 같은 기준).
                    let declared = authKey.map { authentication[$0] != nil } ?? false
                    items.append(DiagnosticItem(severity: .ok, title: "\(prefix)\(label)", detail: ConfigurationError.redact(validated)))
                    items.append(DiagnosticItem(severity: .ok, title: "\(prefix)\(label) 백엔드",
                        detail: backend.description + " — " + (declared ? "인증 선언됨" : "인증 선언 누락")))
                    if backend.kind == .jfrog { jfrogURLs.append(validated) }
                    if let key = authenticationKey(for: validated) { validAuthKeys.append(key) }
                } else {
                    items.append(DiagnosticItem(severity: .error, title: "\(prefix)\(label) URL이 유효하지 않습니다",
                                                detail: "\(ConfigurationError.redact(rawURL)) — 절대 https origin이어야 합니다(setup이 거부하는 값입니다)."))
                }
            }
        }

        // 미러 진단은 `includeMirrors` 일 때만 한다. **여기서 함수를 끝내지 않는다** — 아래의 인증 진단(⑤)은 미러와
        // 무관하게 registries.json 의 진단이므로 호출자가 누구든 계속되어야 한다.
        if includeMirrors {
            let mirrorsPath = (configurationPath as NSString).deletingLastPathComponent + "/mirrors.json"
            let mirrorsReport = MirrorSetup.doctor(path: mirrorsPath, io: io)
            let usesJFrog = registries.values.contains { value in
                value["url"]?.stringValue.map { RegistryBackend.identify($0).kind == .jfrog } ?? false
            }
            // 매핑이 하나도 없는 mirrors.json 은 없는 것과 같다 — 원격 호스트로 직접 나갈 여지가 똑같이 남는다.
            let noMappings = mirrorsReport.status == .missing || (mirrorsReport.status == .ok && mirrorsReport.mappingCount == 0)
            if usesJFrog, noMappings {
                items.append(DiagnosticItem(severity: .warning, title: "\(prefix)외부 호스트 fallback이 남아 있을 수 있습니다",
                    detail: "JFrog 레지스트리가 설정되었으나 mirrors.json이 없거나 매핑이 비어 있습니다 — 원격 저장소 접근 여부를 확인하세요."))
            } else if usesJFrog, mirrorsReport.status == .ok {
                // 매핑이 있다는 것은 «하나 이상 있다»는 뜻일 뿐, 의존성 전체를 덮는다는 뜻이 아니다. doctor 는 의존성 그래프를
                // 보지 않으므로 «fallback 없음»이라고 말하지 않고, 그것을 판정하는 명령으로 안내한다.
                items.append(DiagnosticItem(severity: .ok, title: "\(prefix)mirrors.json 매핑 \(mirrorsReport.mappingCount)개",
                    detail: "해석된 의존성이 전부 미러로 덮이는지는 이 진단이 확인하지 않습니다 — `swiftregistry mirror check`로 확인하세요."))
            }
        }

        // ⑤ 인증 선언 advisory(soft). 위에서 모든 auth 항목의 형식은 검증됐다(로드 가능). 유효 레지스트리의 인증 키
        //    (SwiftPM과 동일 정규화)가 authentication에 없으면 비공개 레지스트리에서 401이 날 수 있어 경고한다(오류 아님). 값 미노출.
        let unauthenticated = Set(validAuthKeys.filter { authentication[$0] == nil }).sorted()
        if validAuthKeys.isEmpty {
            // 유효 레지스트리가 0이면 경고한다. registries가 빈 객체면 위에서 이미 경고했고, `{"[default]":null}`처럼
            // 키는 있으나 모두 부재/무효(오류 없음)인 경우는 여기서 빈 registries와 동일하게 fallback 경고를 낸다(R8-1).
            if !registries.isEmpty, !items.contains(where: { $0.severity == .error }) {
                items.append(DiagnosticItem(severity: .warning, title: "\(prefix)레지스트리가 설정되지 않았습니다",
                                            detail: "기본·scope 레지스트리가 없어(또는 명시적으로 비워져) SwiftPM이 소스 컨트롤(GitHub 등)로 fallback합니다 — `swiftregistry setup`."))
            }
        } else if unauthenticated.isEmpty {
            items.append(DiagnosticItem(severity: .ok, title: "\(prefix)레지스트리 인증 선언됨",
                                        detail: "모든 레지스트리 host에 인증(type 포함)이 선언됨 — 토큰 값은 netrc/keychain에서 관리하며 doctor는 값을 확인하지 않습니다."))
        } else {
            items.append(DiagnosticItem(severity: .warning, title: "\(prefix)일부 레지스트리에 인증이 선언되지 않았습니다",
                                        detail: "\(unauthenticated.joined(separator: ", ")) — 비공개 레지스트리면 `swiftregistry login`(authentication.<host>.type=\"token\" 필요; 토큰은 netrc/keychain에 저장, 이 파일엔 미기록)."))
        }
    }

    /// SwiftPM `authenticationStorageKey(for:)`와 동일하게 레지스트리 URL → authentication 사전 키로 정규화한다:
    /// **소문자 host** + (URL에 포트가 있으면) `:포트`. 손편집된 config(`https://LOCALHOST:8443`)의 인증 매칭을
    /// SwiftPM과 일치시켜, 케이스·포트 차이로 인한 거짓 "인증 없음" 경고를 막는다.
    private static func authenticationKey(for url: String) -> String? {
        guard let parsed = URL(string: url), let host = parsed.host?.lowercased() else { return nil }
        return [host, parsed.port.map(String.init)].compactMap { $0 }.joined(separator: ":")
    }

    /// JSON 값이 불리언인지(타입 검증용).
    private static func isBool(_ value: JSONValue) -> Bool {
        if case .bool = value { return true }
        return false
    }

    /// `security` 블록을 SwiftPM 디코더와 **동일 범위**로 검증한다(검증: upstream RegistryConfiguration Security/Global/
    /// Signing 소스). SwiftPM Codable이 **무시하는 미지 키는 검사하지 않고**(R7-2 — 미래/벤더 키로 거짓 실패 금지), 알려진
    /// 키의 **타입**(객체/문자열/불리언)만 본다. enum 값(onUnsigned 등)·packageOverrides 식별자 키 문법은 버전별 스키마라
    /// doctor가 재구현하지 않는다(§3-규율 2·ponytail). 로드 불가(타입 오류)면 첫 오류 항목을, 없으면 nil.
    private static func securitySchemaError(_ security: [String: JSONValue], prefix: String) -> DiagnosticItem? {
        func err(_ title: String) -> DiagnosticItem {
            DiagnosticItem(severity: .error, title: "\(prefix)\(title)",
                           detail: "SwiftPM이 registries.json을 decode하지 못하는 형식입니다 — 해당 필드의 JSON 타입을 확인하세요.")
        }
        /// 값이 존재(비-null)하는데 객체가 아니면 true.
        func presentNonObject(_ key: String, in object: [String: JSONValue]) -> Bool {
            guard let value = object[key], value != .null else { return false }
            return value.objectValue == nil
        }
        // default(Global): 객체 + signing(객체) + signing의 알려진 필드 타입(문자열/불리언/객체; enum 값은 미검증).
        if presentNonObject("default", in: security) { return err("security.default가 객체가 아닙니다") }
        if let signing = security["default"]?.objectValue?["signing"], signing != .null {
            guard let signingObject = signing.objectValue else { return err("security.default.signing이 객체가 아닙니다") }
            for stringField in ["onUnsigned", "onUntrustedCertificate", "trustedRootCertificatesPath"] {
                if let value = signingObject[stringField], value != .null, value.stringValue == nil {
                    return err("security.default.signing.\(stringField)가 문자열이 아닙니다")
                }
            }
            if let value = signingObject["includeDefaultTrustedRootCertificates"], value != .null, !isBool(value) {
                return err("security.default.signing.includeDefaultTrustedRootCertificates가 불리언이 아닙니다")
            }
            if presentNonObject("validationChecks", in: signingObject) { return err("security.default.signing.validationChecks가 객체가 아닙니다") }
        }
        // override 딕셔너리: 객체 + 각 항목 값이 객체. scopeOverrides 키는 SE-0292 scope여야(SwiftPM이 Scope로 decode).
        for overrideKey in ["registryOverrides", "scopeOverrides", "packageOverrides"] {
            guard let raw = security[overrideKey], raw != .null else { continue }
            guard let overrides = raw.objectValue else { return err("security.\(overrideKey)가 객체가 아닙니다") }
            for entryKey in overrides.keys.sorted() {
                if overrideKey == "scopeOverrides", (try? Scope(entryKey)) == nil {
                    return err("security.scopeOverrides 키 '\(entryKey)'가 유효한 scope가 아닙니다")
                }
                // SwiftPM은 override 값을 **필수** policy 객체로 decode하므로 null·비-객체는 로드 실패 → 오류(R8-3).
                // (단 객체 내부 signing 정책의 깊은 검증은 doctor 범위 밖 — enum 값·식별자 문법은 SwiftPM 위임.)
                if overrides[entryKey]?.objectValue == nil {
                    return err("security.\(overrideKey) '\(entryKey)' 항목이 객체가 아닙니다(null 포함)")
                }
            }
        }
        return nil
    }

    /// 프로젝트 종류에 맞는 registries.json 경로(#60 헬퍼 재사용). analyze(#62)도 scope 매핑 점검에 재사용한다.
    public static func configurationPath(for detection: ProjectDetection) -> String {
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
