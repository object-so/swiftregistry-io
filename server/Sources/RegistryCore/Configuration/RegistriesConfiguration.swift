import Foundation

/// SwiftPM `~/.swiftpm/configuration/registries.json`의 **비파괴** 도메인 모델(#56). 최상위 객체 전체를
/// ``JSONValue`` 로 보존(미지 키 포함)하고, 알려진 필드(`registries`/`version`)만 타입 안전한 접근자·검증
/// 뮤테이터로 다룬다. CLI(#58~)가 이 모델만 쓰고 파일 I/O는 위임받는다.
///
/// **자격증명 비포함**: 토큰은 이 파일(커밋 대상)에 두지 않고 netrc/keychain으로만 다룬다(SKILL 안전 제약).
/// 따라서 이 모델은 토큰 필드를 노출·생성하지 않으며, `authentication` 섹션의 미지 키도 그대로 보존만 한다.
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

    /// JSON 데이터를 파싱한다(최상위가 객체가 아니면 거부). 미지 키는 보존된다.
    public static func parse(_ data: Data) throws -> RegistriesConfiguration {
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        guard let object = value.objectValue else { throw ConfigurationError.notAnObject }
        return RegistriesConfiguration(root: object)
    }

    /// 결정적(정렬 키) 직렬화 — diff/비파괴 머지 친화. 토큰 등 자격증명은 모델에 없으므로 출력에 포함되지 않는다.
    public func serialized() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(root))
    }

    public var version: Int { root["version"]?.intValue ?? Self.currentVersion }

    /// scope(`nil`=기본)의 레지스트리 base URL. 없으면(또는 scope 문법 오류) nil.
    public func registryURL(scope: String?) -> String? {
        guard let key = try? Self.scopeKey(scope) else { return nil }
        return root["registries"]?[key]?["url"]?.stringValue
    }

    /// scope(`nil`=기본)에 레지스트리를 설정한다 — 다른 scope·미지 키(`supportsAvailability` 등)를 보존하고
    /// `url`만 갱신한다. URL은 절대 https origin, scope는 SE-0292 문법으로 검증한다(위반 시 throw).
    public mutating func setRegistry(scope: String?, url: String) throws {
        let validatedURL = try Self.validateRegistryURL(url)
        let key = try Self.scopeKey(scope)
        var registries = root["registries"]?.objectValue ?? [:]
        var entry = registries[key]?.objectValue ?? [:]
        entry["url"] = .string(validatedURL)
        registries[key] = .object(entry)
        root["registries"] = .object(registries)
        if root["version"] == nil { root["version"] = .int(Self.currentVersion) }
    }

    /// scope(`nil`=기본)의 레지스트리 항목을 제거한다(다른 scope·미지 키 보존). 없으면 no-op.
    public mutating func removeRegistry(scope: String?) {
        guard let key = try? Self.scopeKey(scope), var registries = root["registries"]?.objectValue else { return }
        registries[key] = nil
        root["registries"] = .object(registries)
    }

    /// scope(`nil`=기본) → registries 객체 키. 기본은 `[default]`, 그 외는 SE-0292 ``Scope`` 정규형(소문자).
    static func scopeKey(_ scope: String?) throws -> String {
        guard let scope else { return defaultScopeKey }
        do { return try Scope(scope).value } catch { throw ConfigurationError.invalidScope(scope) }
    }

    /// 레지스트리 base URL 검증: 절대 **https origin**(scheme+host)만 허용. http·상대·userinfo 포함·malformed는 거부.
    static func validateRegistryURL(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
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

    public var description: String {
        switch self {
        case .notAnObject:
            return "구성 파일의 최상위가 JSON 객체가 아닙니다."
        case .invalidRegistryURL(let raw):
            return "레지스트리 URL은 절대 https origin이어야 합니다(자격증명·경로 없는 scheme+host): '\(raw)'."
        case .invalidScope(let raw):
            return "유효하지 않은 scope입니다(SE-0292 문법): '\(raw)'."
        case .invalidMirror(let raw):
            return "유효하지 않은 mirror 엔드포인트입니다(비어 있거나 URL 형식 아님): '\(raw)'."
        }
    }
}
