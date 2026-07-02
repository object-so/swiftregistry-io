import Foundation

/// SwiftPM `~/.swiftpm/configuration/registries.json`의 **비파괴** 도메인 모델(#56). 최상위 객체 전체를
/// ``JSONValue`` 로 보존(미지 키 포함)하고, 알려진 필드(`registries`/`version`)만 타입 안전한 접근자·검증
/// 뮤테이터로 다룬다. CLI(#58~)가 이 모델만 쓰고 파일 I/O는 위임받는다.
///
/// **자격증명 비포함**: 토큰 등 비밀은 이 파일(커밋 대상)에 두지 않고 netrc/keychain으로만 다룬다(SKILL 안전 제약).
/// 따라서 이 모델은 토큰 필드를 노출·생성하지 않는다. 단 `authentication.<host>.type`(SE-0378)은 **비밀이 아니라
/// "이 host는 토큰 인증"이라는 선언**이므로 `setAuthentication`으로 upsert할 수 있다(값은 항상 `type`뿐, 토큰 없음).
public struct RegistriesConfiguration: Equatable, Sendable {
    /// 최상위 JSON 객체(미지 키 포함 — 비파괴 보존). 알려진 키는 접근자로 다룬다.
    public private(set) var root: [String: JSONValue]

    /// SwiftPM 기본(scope 없는) 레지스트리 키.
    public static let defaultScopeKey = "[default]"
    public static let currentVersion = 1

    /// 빈 구성(`registries`/`authentication` 빈 객체 + `version`).
    public init() {
        root = [
            "registries": .object([:]),
            "authentication": .object([:]),
            "version": .int(Self.currentVersion),
        ]
    }

    public init(root: [String: JSONValue]) { self.root = root }

    /// 두 구성을 병합한다 — SwiftPM의 **프로젝트-로컬 + 사용자-레벨**(`~/.swiftpm/configuration/registries.json`) 병합과
    /// 동형으로, `higher`(로컬)의 `registries`/`authentication` 항목이 `lower`(사용자)의 같은 키를 덮어쓴다(로컬 우선).
    /// 한쪽이 nil이면 다른 쪽을 그대로 돌려준다(둘 다 nil이면 nil). 미지 상위 키는 `lower`의 것을 보존한다.
    public static func merged(_ higher: RegistriesConfiguration?, over lower: RegistriesConfiguration?) -> RegistriesConfiguration? {
        guard let higher else { return lower }
        guard let lower else { return higher }
        var root = lower.root
        for section in ["registries", "authentication"] {
            var merged = lower.root[section]?.objectValue ?? [:]
            for (key, value) in higher.root[section]?.objectValue ?? [:] {
                // scope/host 키는 **대소문자 무시**로 비교되므로(`registryURL`도 그렇게 조회), `lower`의 같은(케이스 무시) 키를
                // 모두 제거한 뒤 `higher`(로컬) 키를 넣는다 — 로컬 우선이 case-insensitive 조회에서도 지켜지도록(예: 전역 `Acme` ✕ 로컬 `acme`).
                for existing in merged.keys where existing.caseInsensitiveCompare(key) == .orderedSame { merged[existing] = nil }
                merged[key] = value
            }
            if !merged.isEmpty { root[section] = .object(merged) }
        }
        return RegistriesConfiguration(root: root)
    }

    /// JSON 데이터를 파싱한다(최상위가 객체가 아니면 거부). 미지 키는 보존된다.
    public static func parse(_ data: Data) throws -> RegistriesConfiguration {
        let value = try JSONValue.parse(data)
        guard let object = value.objectValue else { throw ConfigurationError.notAnObject }
        return RegistriesConfiguration(root: object)
    }

    /// 결정적(정렬 키·2-스페이스) 직렬화 — diff/비파괴 머지 친화. 수치는 원시 lexeme을 verbatim으로 보존한다
    /// (임의 정밀도 손실 없음). 토큰 등 자격증명은 모델에 없으므로 출력에 포함되지 않는다.
    public func serialized() throws -> Data {
        JSONValue.object(root).serialized()
    }

    public var version: Int { root["version"]?.intValue ?? Self.currentVersion }

    /// scope(`nil`=기본)의 레지스트리 base URL. 없으면(또는 scope 문법 오류) nil. 기존 키는 **대소문자 무시**로 찾는다.
    public func registryURL(scope: String?) -> String? {
        guard let key = try? Self.scopeKey(scope), let registries = root["registries"]?.objectValue else { return nil }
        let resolved = Self.existingScopeKey(key, in: registries) ?? key
        return registries[resolved]?["url"]?.stringValue
    }

    /// scope(`nil`=기본)에 레지스트리를 설정한다 — 다른 scope·미지 키(`supportsAvailability` 등)를 보존하고
    /// `url`만 갱신한다. URL은 절대 https origin, scope는 SE-0292 문법으로 검증한다(위반 시 throw).
    public mutating func setRegistry(scope: String?, url: String) throws {
        let validatedURL = try Self.validateRegistryURL(url)
        let requestedKey = try Self.scopeKey(scope)
        var registries = root["registries"]?.objectValue ?? [:]
        // 기존(대소문자 무시) 매치를 **모두** 찾는다 — `"Acme"`/`"acme"` 같은 케이스 중복(이전 도구·수동 편집)을
        // 하나로 collapse한다(비파괴 의도와 충돌하던 stale 중복 제거 — #56 Codex R2). 첫 매치의 표기·미지 키를 보존.
        let matches = Self.scopeKeys(matching: requestedKey, in: registries)
        let canonicalKey = matches.first ?? requestedKey
        var entry = matches.first.flatMap { registries[$0]?.objectValue } ?? [:]
        entry["url"] = .string(validatedURL)
        for match in matches { registries[match] = nil }
        registries[canonicalKey] = .object(entry)
        root["registries"] = .object(registries)
        if root["version"] == nil { root["version"] = .int(Self.currentVersion) }
    }

    /// scope(`nil`=기본)의 레지스트리 항목을 제거한다(다른 scope·미지 키 보존). 기존 키는 대소문자 무시로 찾는다. 없으면 no-op.
    public mutating func removeRegistry(scope: String?) {
        guard let key = try? Self.scopeKey(scope), var registries = root["registries"]?.objectValue else { return }
        for match in Self.scopeKeys(matching: key, in: registries) { registries[match] = nil }   // 케이스 중복 모두 제거
        root["registries"] = .object(registries)
    }

    // MARK: - authentication (SE-0378) — 인증방식 선언(`type`)만, 토큰 등 비밀은 만들지 않는다.

    /// host의 `authentication.<host>.type`(없으면 nil). host 키는 **대소문자 무시**로 찾는다(host는 대소문자 무관).
    public func authenticationType(host: String) -> String? {
        guard let authentication = root["authentication"]?.objectValue,
              let key = Self.hostKeys(matching: host, in: authentication).first else { return nil }
        return authentication[key]?["type"]?.stringValue
    }

    /// host에 `authentication.<host>` 항목이 있는가(대소문자 무시). logout이 **제거할 것이 없을 때** 재직렬화·백업·재작성을
    /// 건너뛰기 위한 판별용(do-no-harm — 무관한 파일을 건드리지 않는다).
    public func hasAuthentication(host: String) -> Bool {
        guard let key = try? Self.validateHost(host),
              let authentication = root["authentication"]?.objectValue else { return false }
        return !Self.hostKeys(matching: key, in: authentication).isEmpty
    }

    /// `authentication.<host>.type`을 upsert한다(기본 `"token"`, SE-0378). 다른 host·host 항목 내 미지 키는 보존하고
    /// `type`만 갱신한다(do-no-harm). host는 bare host 문법으로 검증(scheme/경로/자격증명/공백 거부). **토큰 등 비밀은
    /// 만들지 않는다** — `type`은 SwiftPM에 "이 host는 토큰 인증"임을 알리는 비밀 아닌 선언일 뿐이다.
    public mutating func setAuthentication(host: String, type: String = "token") throws {
        let requestedKey = try Self.validateHost(host)
        // do-no-harm: 기존 `authentication`이 객체도 null도 아니면(문자열·배열 등) malformed → 거부(덮어쓰지 않음).
        if let existing = root["authentication"], existing.objectValue == nil, existing != .null {
            throw ConfigurationError.malformedAuthentication
        }
        var authentication = root["authentication"]?.objectValue ?? [:]
        // SwiftPM은 `authentication`을 **소문자 host 키**로 조회한다(RegistryConfiguration.authenticationStorageKey).
        // 케이스 변형(`Host`/`host`)을 collapse하되 정본 키를 **소문자로 재삽입**해 SwiftPM이 항목을 찾게 한다
        // (첫 매치의 미지 엔트리 키는 보존, `type`만 갱신). 포트는 소문자화가 무해하므로 그대로 유지된다.
        let matches = Self.hostKeys(matching: requestedKey, in: authentication)
        let canonicalKey = requestedKey.lowercased()
        var entry = matches.first.flatMap { authentication[$0]?.objectValue } ?? [:]
        entry["type"] = .string(type)
        for match in matches { authentication[match] = nil }
        authentication[canonicalKey] = .object(entry)
        root["authentication"] = .object(authentication)
        if root["version"] == nil { root["version"] = .int(Self.currentVersion) }
    }

    /// host의 `authentication.<host>` 항목을 제거한다(다른 host·미지 키 보존). host는 대소문자 무시로 찾는다. 없으면 no-op.
    public mutating func removeAuthentication(host: String) {
        guard let requestedKey = try? Self.validateHost(host),
              var authentication = root["authentication"]?.objectValue else { return }
        for match in Self.hostKeys(matching: requestedKey, in: authentication) { authentication[match] = nil }
        root["authentication"] = .object(authentication)
    }

    /// `authentication`에서 host와 **대소문자 무시**로 일치하는 모든 키(정렬, 결정적). host는 대소문자 무관이므로
    /// 케이스 변형을 한꺼번에 collapse하는 데 쓴다(scope의 ``scopeKeys``와 동형).
    static func hostKeys(matching host: String, in authentication: [String: JSONValue]) -> [String] {
        authentication.keys.filter { $0.caseInsensitiveCompare(host) == .orderedSame }.sorted()
    }

    /// host 키 검증: non-empty bare host(선택적 `:port`). scheme(`://`)·경로(`/`)·자격증명(`@`)·공백/제어문자는 거부한다
    /// (registries.json 키에 URL·자격증명이 섞이지 않도록). 원래 표기를 보존한다(trim만).
    static func validateHost(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("://"), !trimmed.contains("/"), !trimmed.contains("@"),
              !trimmed.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else {
            throw ConfigurationError.invalidHost(raw)
        }
        return trimmed
    }

    /// scope(`nil`=기본) → registries 객체 키. 기본은 `[default]`. 그 외는 **원래 대소문자를 보존**한다 —
    /// SwiftPM이 `swift package-registry set --scope Acme`로 키를 `"Acme"` 그대로 쓰므로, 소문자 정규화하면 기존
    /// 키를 못 찾아 중복 키가 생긴다(비파괴 위반). 문법만 SE-0292 ``Scope``로 검증하고 raw(trim)를 키로 쓴다.
    static func scopeKey(_ scope: String?) throws -> String {
        guard let scope else { return defaultScopeKey }
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        do { _ = try Scope(trimmed) } catch { throw ConfigurationError.invalidScope(scope) }
        return trimmed
    }

    /// `registries`에서 주어진 scope 키와 **대소문자 무시**로 일치하는 **모든** 키(정렬, 결정적). SE-0292 scope는
    /// 대소문자 무관하므로, 케이스 변형(`Acme`/`acme`)을 한꺼번에 collapse하는 데 쓴다.
    static func scopeKeys(matching key: String, in registries: [String: JSONValue]) -> [String] {
        registries.keys.filter { $0.caseInsensitiveCompare(key) == .orderedSame }.sorted()
    }

    /// 첫(정렬상) 대소문자 무시 일치 키(조회용).
    static func existingScopeKey(_ key: String, in registries: [String: JSONValue]) -> String? {
        scopeKeys(matching: key, in: registries).first
    }

    /// 레지스트리 base URL 검증: 절대 **https** + host 필수. **자격증명·모호성 벡터 차단**(#56 P2): userinfo
    /// (`user[:pass]@`)·**query**(`?token=…`)·**fragment**(`#…`)를 가지면 거부한다(커밋 대상 파일로 토큰이
    /// 새지 않도록). **path는 허용**한다 — 실제 레지스트리 base URL은 경로를 포함한다(예: Artifactory
    /// `https://host/artifactory/api/swift/`). http·상대·malformed도 거부.
    static func validateRegistryURL(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else {
            throw ConfigurationError.invalidRegistryURL(raw)
        }
        return trimmed
    }
}

/// SwiftPM 구성(registries/mirrors) 모델의 파싱·검증 실패 사유(#56).
public enum ConfigurationError: Error, Equatable, CustomStringConvertible {
    /// 최상위가 JSON 객체가 아니다.
    case notAnObject
    /// 레지스트리 base URL이 절대 https origin이 아니다.
    case invalidRegistryURL(String)
    /// scope가 SE-0292 문법에 맞지 않는다.
    case invalidScope(String)
    /// mirror 매핑의 original/mirror 엔드포인트가 비었거나 형식이 유효하지 않다.
    case invalidMirror(String)
    /// authentication host 키가 bare host 문법에 맞지 않는다(scheme·경로·자격증명·공백 포함).
    case invalidHost(String)
    /// 기존 `authentication` 섹션이 JSON 객체(또는 null)가 아니다 — do-no-harm으로 덮어쓰지 않고 거부한다.
    case malformedAuthentication

    public var description: String {
        switch self {
        case .notAnObject:
            return "구성 파일의 최상위가 JSON 객체가 아닙니다."
        case .invalidRegistryURL(let raw):
            return "레지스트리 URL은 절대 https origin이어야 합니다(자격증명·경로 없는 scheme+host): '\(Self.redact(raw))'."
        case .invalidScope(let raw):
            return "유효하지 않은 scope입니다(SE-0292 문법): '\(Self.redact(raw))'."
        case .invalidMirror(let raw):
            return "유효하지 않은 mirror 엔드포인트입니다(비어 있거나 URL 형식 아님): '\(Self.redact(raw))'."
        case .invalidHost(let raw):
            return "유효하지 않은 host입니다(scheme·경로·자격증명·공백 없는 bare host여야 함): '\(Self.redact(raw))'."
        case .malformedAuthentication:
            return "기존 authentication 섹션이 JSON 객체가 아니어서 do-no-harm으로 거부했습니다(덮어쓰지 않음)."
        }
    }

    /// 거부된 값을 에러 메시지에 넣기 전 **비밀이 될 수 없는 부분(scheme·host)만** 남기고 나머지를 모두 버린다
    /// (보안 제품 — userinfo·password·query·fragment·path는 전부 토큰/비밀 벡터이므로 일절 echo하지 않는다).
    /// 부분 마스킹(문자열 휴리스틱)은 `@`·`?`·`#`의 임의 배치에서 비밀을 흘리는 엣지케이스가 끊이지 않아(순서를
    /// 바꿔도 다른 패턴이 뚫린다), 구조를 신뢰 가능하게 파싱(`URLComponents`)해 **host만** 추출하는 방식으로
    /// 일괄 차단한다. 깔끔히 파싱되지 않으면 값을 통째로 가린다. `description`이 곧 로그에 찍히는 문자열이므로
    /// 여기서 차단해야 한다(`raw` associated value 자체는 프로그램적 접근을 위해 보존).
    static func redact(_ raw: String) -> String {
        if let components = URLComponents(string: raw), let host = components.host {
            // host는 퍼센트 디코딩될 수 있어 제어문자(CRLF 등)가 섞이면 로그 인젝션 벡터가 되므로 제거한다(로그 위생).
            let safe = String(String.UnicodeScalarView(host.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }))
            if !safe.isEmpty {
                return components.scheme.map { "\($0)://\(safe)" } ?? safe   // 예: https://host (자격증명·경로·쿼리 제거)
            }
        }
        return "(자격증명 보호를 위해 가려짐)"
    }
}
