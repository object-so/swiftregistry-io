import Foundation

/// SwiftPM `mirrors.json`(의존성 미러 매핑)의 **비파괴** 도메인 모델(#56). 원격 URL(`original`)을 레지스트리/
/// 내부 미러(`mirror`)로 매핑한다. 최상위 객체와 각 항목의 미지 키를 ``JSONValue`` 로 보존하고, `object` 배열의
/// 매핑만 타입 안전하게 다룬다(upsert는 `original` 기준 — 중복 원격을 만들지 않는다).
public struct MirrorsConfiguration: Equatable, Sendable {
    /// 최상위 JSON 객체(미지 키 포함 — 비파괴 보존).
    public private(set) var root: [String: JSONValue]

    public static let currentVersion = 1

    public init() {
        root = ["object": .array([]), "version": .int(Self.currentVersion)]
    }

    public init(root: [String: JSONValue]) { self.root = root }

    public static func parse(_ data: Data) throws -> MirrorsConfiguration {
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        guard let object = value.objectValue else { throw ConfigurationError.notAnObject }
        return MirrorsConfiguration(root: object)
    }

    public func serialized() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(root))
    }

    public var version: Int { root["version"]?.intValue ?? Self.currentVersion }

    /// 원격→미러 매핑 한 건.
    public struct Mapping: Equatable, Sendable {
        public let original: String
        public let mirror: String
        public init(original: String, mirror: String) { self.original = original; self.mirror = mirror }
    }

    /// 현재 매핑 목록(original/mirror가 모두 문자열인 항목만; 미지 키는 보존되지만 여기엔 노출되지 않음).
    public var mappings: [Mapping] {
        (root["object"]?.arrayValue ?? []).compactMap { item in
            guard let original = item["original"]?.stringValue, let mirror = item["mirror"]?.stringValue else { return nil }
            return Mapping(original: original, mirror: mirror)
        }
    }

    /// `original`→`mirror` 매핑을 추가/갱신한다(같은 `original`이면 그 항목의 미지 키를 보존하고 `mirror`만 갱신).
    /// 두 엔드포인트 모두 형식 검증(비어 있지 않고 URL/scp 형태). 다른 매핑·미지 최상위 키는 보존한다.
    public mutating func setMirror(original: String, mirror: String) throws {
        let validatedOriginal = try Self.validateEndpoint(original)
        let validatedMirror = try Self.validateEndpoint(mirror)
        var list = root["object"]?.arrayValue ?? []
        if let index = list.firstIndex(where: { $0["original"]?.stringValue == validatedOriginal }) {
            var entry = list[index].objectValue ?? [:]
            entry["mirror"] = .string(validatedMirror)
            list[index] = .object(entry)
        } else {
            list.append(.object(["original": .string(validatedOriginal), "mirror": .string(validatedMirror)]))
        }
        root["object"] = .array(list)
        if root["version"] == nil { root["version"] = .int(Self.currentVersion) }
    }

    /// `original` 매핑을 제거한다(다른 매핑·미지 키 보존). 없으면 no-op.
    public mutating func removeMirror(original: String) {
        guard var list = root["object"]?.arrayValue else { return }
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        list.removeAll { $0["original"]?.stringValue == trimmed }
        root["object"] = .array(list)
    }

    /// mirror 엔드포인트 검증: 비어 있지 않고 URL(scheme 포함) 또는 scp 형태(`user@host:path`)여야 한다.
    /// (정밀 정규화는 setup 명령(#59/#60)의 책임 — 여기선 모델 단계의 최소 형식 검증만.)
    static func validateEndpoint(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ConfigurationError.invalidMirror(raw) }
        let looksLikeURL = trimmed.contains("://")
        let looksLikeSCP = trimmed.contains("@") && trimmed.contains(":")
        guard looksLikeURL || looksLikeSCP else { throw ConfigurationError.invalidMirror(raw) }
        return trimmed
    }
}
