import Foundation

/// 임의 JSON 값의 round-trip 가능한 표현(#56). SwiftPM `registries.json`·`mirrors.json`을 **비파괴**로 다루기
/// 위한 토대 — 모델이 모르는 키도 디코딩→인코딩에서 그대로 보존한다(객체 키 **순서는 보존하지 않음**: JSON
/// 객체는 순서 무의미이고, 비파괴 머지는 키·값 보존만 요구한다). CLI(#58~)가 알려진 필드만 타입 안전하게
/// 읽고/쓰며 나머지는 보존한다.
public enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        // Bool을 Int/Double보다 먼저 시도한다 — JSON `true`/`false`가 수치로 잘못 해석되지 않도록(역도 마찬가지).
        if let bool = try? container.decode(Bool.self) { self = .bool(bool); return }
        if let int = try? container.decode(Int.self) { self = .int(int); return }
        if let double = try? container.decode(Double.self) { self = .double(double); return }
        if let string = try? container.decode(String.self) { self = .string(string); return }
        if let array = try? container.decode([JSONValue].self) { self = .array(array); return }
        if let object = try? container.decode([String: JSONValue].self) { self = .object(object); return }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "지원하지 않는 JSON 값입니다.")
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

public extension JSONValue {
    var objectValue: [String: JSONValue]? { if case .object(let value) = self { return value }; return nil }
    var arrayValue: [JSONValue]? { if case .array(let value) = self { return value }; return nil }
    var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    var intValue: Int? { if case .int(let value) = self { return value }; return nil }

    /// 객체 값의 키 조회(객체가 아니면 nil).
    subscript(_ key: String) -> JSONValue? { objectValue?[key] }
}
