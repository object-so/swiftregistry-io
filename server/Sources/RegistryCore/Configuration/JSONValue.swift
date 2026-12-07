import Foundation

/// 임의 JSON 값의 **정확한 round-trip** 표현(#56). SwiftPM `registries.json`·`mirrors.json`을 **비파괴**로 다루기
/// 위한 토대 — 모델이 모르는 키도 디코딩→인코딩에서 그대로 보존한다.
///
/// 수치는 **원시 lexeme(`.number(String)`)** 로 보관한다: Foundation `Decimal`은 38 유효자리에서 반올림하고
/// `Double`은 큰 정수를 지수 표기로 손상시키므로(둘 다 비파괴 위반), 파싱 시 숫자 토큰의 원문 문자열을 그대로
/// 들고 직렬화 시 verbatim으로 다시 쓴다(50자리 정수·고정밀 소수도 손실 없음). 이를 위해 Foundation의
/// `JSONDecoder/JSONEncoder`(수치를 항상 `Double/Decimal`로 강제)를 쓰지 않고, 아래 작은 재귀하강 파서/
/// 시리얼라이저를 직접 둔다. 객체 키 **순서는 보존하지 않으며**(JSON 객체는 순서 무의미), 직렬화는 결정성을
/// 위해 키를 정렬한다.
public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    /// 원시 수치 lexeme(JSON number 문법 검증을 통과한 원문). 임의 정밀도로 정확히 round-trip된다.
    case number(String)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

public extension JSONValue {
    var objectValue: [String: JSONValue]? { if case .object(let value) = self { return value }; return nil }
    var arrayValue: [JSONValue]? { if case .array(let value) = self { return value }; return nil }
    var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    /// 수치가 `Int`에 정확히 들어맞으면 그 값(아니면 nil — lexeme은 보존됨). `version` 등 작은 정수 조회용.
    var intValue: Int? { if case .number(let value) = self { return Int(value) }; return nil }
    var doubleValue: Double? { if case .number(let value) = self { return Double(value) }; return nil }

    /// `Int`를 수치 lexeme으로 만드는 편의 생성자(`version` 등 작은 정수 세팅용). `.int(1)`로 호출.
    static func int(_ value: Int) -> JSONValue { .number(String(value)) }

    /// 객체 값의 키 조회(객체가 아니면 nil).
    subscript(_ key: String) -> JSONValue? { objectValue?[key] }

    /// UTF-8 JSON 바이트를 파싱한다(최상위 값 1개 + 후행 공백만 허용). 임의 정밀도 수치를 lexeme으로 보존한다.
    static func parse(_ data: Data, rejectDuplicateKeys: Bool = false) throws -> JSONValue {
        var bytes = Array(data)
        // 선행 UTF-8 BOM(EF BB BF)을 1회 스킵 — 기존 config가 BOM으로 시작해도 파싱·비파괴 머지가 가능하게
        // (RFC 8259는 BOM을 금지하나 관용적으로 무시; SwiftPM 자체 config 명령도 BOM 파일을 읽는다).
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        var scanner = JSONScanner(bytes, rejectDuplicateKeys: rejectDuplicateKeys)
        let value = try scanner.parseValue(depth: 0)
        scanner.skipWhitespace()
        guard scanner.isAtEnd else { throw JSONParseError.trailingData(offset: scanner.offset) }
        return value
    }

    /// 결정적(정렬 키·2-스페이스 들여쓰기) 직렬화. **수치는 원시 lexeme을 verbatim**으로 쓴다(손실 없음).
    func serialized() -> Data { Data(JSONSerializer.string(self, indent: 0).utf8) }
}

/// JSON 파싱 실패 사유(#56). 모두 바이트 오프셋을 동반한다(진단용 — 비밀은 담지 않는다).
public enum JSONParseError: Error, Equatable, CustomStringConvertible {
    case unexpectedEnd
    case unexpectedCharacter(offset: Int)
    case invalidNumber(offset: Int)
    case invalidString(offset: Int)
    case invalidEscape(offset: Int)
    case trailingData(offset: Int)
    case depthExceeded(offset: Int)
    case duplicateKey(offset: Int)

    public var description: String {
        switch self {
        case .duplicateKey(let o): return "오프셋 \(o)에 중복된 객체 키가 있습니다."
        case .unexpectedEnd: return "JSON이 예기치 않게 끝났습니다."
        case .unexpectedCharacter(let o): return "오프셋 \(o)에 예기치 않은 문자가 있습니다."
        case .invalidNumber(let o): return "오프셋 \(o)의 수치 형식이 유효하지 않습니다."
        case .invalidString(let o): return "오프셋 \(o)의 문자열(제어문자 미이스케이프 등)이 유효하지 않습니다."
        case .invalidEscape(let o): return "오프셋 \(o)의 이스케이프가 유효하지 않습니다."
        case .trailingData(let o): return "오프셋 \(o) 이후에 불필요한 데이터가 있습니다."
        case .depthExceeded(let o): return "오프셋 \(o)에서 중첩 깊이 한도를 초과했습니다."
        }
    }
}

/// 작은 재귀하강 JSON 파서(UTF-8 바이트 기반). 수치는 lexeme으로 보존, 문자열 이스케이프(서러게이트 페어 포함)
/// 해석, 깊이 제한으로 악성 입력 방어. RFC 8259 부분집합(최상위 값 + 후행 공백).
private struct JSONScanner {
    private let bytes: [UInt8]
    private let rejectDuplicateKeys: Bool
    private(set) var offset = 0
    private static let maxDepth = 512

    init(_ bytes: [UInt8], rejectDuplicateKeys: Bool) {
        self.bytes = bytes
        self.rejectDuplicateKeys = rejectDuplicateKeys
    }

    var isAtEnd: Bool { offset >= bytes.count }
    private var current: UInt8 { bytes[offset] }

    mutating func skipWhitespace() {
        while offset < bytes.count {
            switch bytes[offset] {
            case 0x20, 0x09, 0x0A, 0x0D: offset += 1   // space tab newline carriage-return
            default: return
            }
        }
    }

    mutating func parseValue(depth: Int) throws -> JSONValue {
        guard depth <= Self.maxDepth else { throw JSONParseError.depthExceeded(offset: offset) }
        skipWhitespace()
        guard !isAtEnd else { throw JSONParseError.unexpectedEnd }
        switch current {
        case UInt8(ascii: "{"): return try parseObject(depth: depth)
        case UInt8(ascii: "["): return try parseArray(depth: depth)
        case UInt8(ascii: "\""): return .string(try parseString())
        case UInt8(ascii: "t"): try expect("true"); return .bool(true)
        case UInt8(ascii: "f"): try expect("false"); return .bool(false)
        case UInt8(ascii: "n"): try expect("null"); return .null
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(try parseNumber())
        default: throw JSONParseError.unexpectedCharacter(offset: offset)
        }
    }

    private mutating func expect(_ literal: String) throws {
        for byte in literal.utf8 {
            guard !isAtEnd, current == byte else { throw JSONParseError.unexpectedCharacter(offset: offset) }
            offset += 1
        }
    }

    private mutating func parseObject(depth: Int) throws -> JSONValue {
        offset += 1   // consume '{'
        var result: [String: JSONValue] = [:]
        skipWhitespace()
        if !isAtEnd, current == UInt8(ascii: "}") { offset += 1; return .object(result) }
        while true {
            skipWhitespace()
            guard !isAtEnd, current == UInt8(ascii: "\"") else { throw JSONParseError.unexpectedCharacter(offset: offset) }
            let start = offset
            let key = try parseString()
            if rejectDuplicateKeys, result[key] != nil { throw JSONParseError.duplicateKey(offset: start) }
            skipWhitespace()
            guard !isAtEnd, current == UInt8(ascii: ":") else { throw JSONParseError.unexpectedCharacter(offset: offset) }
            offset += 1
            result[key] = try parseValue(depth: depth + 1)
            skipWhitespace()
            guard !isAtEnd else { throw JSONParseError.unexpectedEnd }
            if current == UInt8(ascii: ",") { offset += 1; continue }
            if current == UInt8(ascii: "}") { offset += 1; return .object(result) }
            throw JSONParseError.unexpectedCharacter(offset: offset)
        }
    }

    private mutating func parseArray(depth: Int) throws -> JSONValue {
        offset += 1   // consume '['
        var result: [JSONValue] = []
        skipWhitespace()
        if !isAtEnd, current == UInt8(ascii: "]") { offset += 1; return .array(result) }
        while true {
            result.append(try parseValue(depth: depth + 1))
            skipWhitespace()
            guard !isAtEnd else { throw JSONParseError.unexpectedEnd }
            if current == UInt8(ascii: ",") { offset += 1; continue }
            if current == UInt8(ascii: "]") { offset += 1; return .array(result) }
            throw JSONParseError.unexpectedCharacter(offset: offset)
        }
    }

    /// JSON number 문법을 검증하며 원문 lexeme을 캡처한다: `-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`.
    private mutating func parseNumber() throws -> String {
        let start = offset
        func digit(_ b: UInt8) -> Bool { b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9") }
        if !isAtEnd, current == UInt8(ascii: "-") { offset += 1 }
        guard !isAtEnd, digit(current) else { throw JSONParseError.invalidNumber(offset: start) }
        if current == UInt8(ascii: "0") {
            offset += 1   // 선행 0은 단독만 허용(`01` 금지)
        } else {
            while !isAtEnd, digit(current) { offset += 1 }
        }
        if !isAtEnd, current == UInt8(ascii: ".") {
            offset += 1
            guard !isAtEnd, digit(current) else { throw JSONParseError.invalidNumber(offset: start) }
            while !isAtEnd, digit(current) { offset += 1 }
        }
        if !isAtEnd, current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
            offset += 1
            if !isAtEnd, current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { offset += 1 }
            guard !isAtEnd, digit(current) else { throw JSONParseError.invalidNumber(offset: start) }
            while !isAtEnd, digit(current) { offset += 1 }
        }
        return String(decoding: bytes[start..<offset], as: UTF8.self)
    }

    /// 문자열을 파싱한다(현재 바이트는 여는 `"`). 이스케이프(`\" \\ \/ \b \f \n \r \t \uXXXX`, 서러게이트 페어)를
    /// 해석하고 미이스케이프 제어문자를 거부한다. 결과는 UTF-8 바이트로 누적해 마지막에 String으로 디코딩한다.
    private mutating func parseString() throws -> String {
        offset += 1   // consume opening quote
        var out: [UInt8] = []
        while true {
            guard !isAtEnd else { throw JSONParseError.unexpectedEnd }
            let b = current
            if b == UInt8(ascii: "\"") {
                offset += 1
                // 무효 UTF-8(예: 외톨이 0xFF·절단된 멀티바이트)은 **거부**한다(FFFD 무성 치환 금지 — 비파괴 위반·
                // round-trip 시 입력 바이트 변형). Foundation JSONDecoder와 동일하게 throw로 승격.
                guard let string = String(bytes: out, encoding: .utf8) else { throw JSONParseError.invalidString(offset: offset) }
                return string
            }
            if b == UInt8(ascii: "\\") {
                offset += 1
                guard !isAtEnd else { throw JSONParseError.unexpectedEnd }
                switch current {
                case UInt8(ascii: "\""): out.append(0x22); offset += 1
                case UInt8(ascii: "\\"): out.append(0x5C); offset += 1
                case UInt8(ascii: "/"): out.append(0x2F); offset += 1
                case UInt8(ascii: "b"): out.append(0x08); offset += 1
                case UInt8(ascii: "f"): out.append(0x0C); offset += 1
                case UInt8(ascii: "n"): out.append(0x0A); offset += 1
                case UInt8(ascii: "r"): out.append(0x0D); offset += 1
                case UInt8(ascii: "t"): out.append(0x09); offset += 1
                case UInt8(ascii: "u"): appendScalarUTF8(try parseUnicodeEscape(), to: &out)
                default: throw JSONParseError.invalidEscape(offset: offset)
                }
            } else if b < 0x20 {
                throw JSONParseError.invalidString(offset: offset)   // 미이스케이프 제어문자 금지(RFC 8259)
            } else {
                out.append(b); offset += 1   // UTF-8 멀티바이트는 verbatim 복사로 보존
            }
        }
    }

    /// `\u` 이스케이프를 해석한다(현재 바이트는 `u`). 상위 서러게이트면 뒤따르는 `\u` 하위 서러게이트와 결합한다.
    /// 짝이 맞지 않는 서러게이트는 U+FFFD(대체 문자)로 처리한다(Foundation과 동일한 관용).
    private mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
        offset += 1   // consume 'u'
        let high = try readHex4()
        if high >= 0xD800, high <= 0xDBFF {
            // 상위 서러게이트 — `\uXXXX` 하위 서러게이트가 따라와야 BMP 외 문자를 구성.
            if offset + 1 < bytes.count, bytes[offset] == UInt8(ascii: "\\"), bytes[offset + 1] == UInt8(ascii: "u") {
                offset += 2
                let low = try readHex4()
                if low >= 0xDC00, low <= 0xDFFF {
                    let combined = 0x10000 + (Int(high) - 0xD800) * 0x400 + (Int(low) - 0xDC00)
                    return Unicode.Scalar(combined) ?? Unicode.Scalar(0xFFFD)!
                }
                // 둘째가 하위 서러게이트가 아니다 — 방금 소비한 `\uXXXX`(6바이트)를 되감아 parseString 메인 루프가
                // 그 이스케이프를 독립 재처리하게 한다(단위별 1:1 FFFD/문자; 둘째 단위의 유효 문자 손실 방지).
                offset -= 6
                return Unicode.Scalar(0xFFFD)!   // 짝 없는 상위 서러게이트(둘째 이스케이프는 되감김)
            }
            return Unicode.Scalar(0xFFFD)!   // 짝 없는 상위 서러게이트
        }
        if high >= 0xDC00, high <= 0xDFFF { return Unicode.Scalar(0xFFFD)! }   // 짝 없는 하위 서러게이트
        return Unicode.Scalar(high) ?? Unicode.Scalar(0xFFFD)!
    }

    private mutating func readHex4() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard !isAtEnd else { throw JSONParseError.unexpectedEnd }
            let b = current
            let nibble: UInt32
            switch b {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): nibble = UInt32(b - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): nibble = UInt32(b - UInt8(ascii: "a")) + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): nibble = UInt32(b - UInt8(ascii: "A")) + 10
            default: throw JSONParseError.invalidEscape(offset: offset)
            }
            value = value << 4 | nibble
            offset += 1
        }
        return value
    }

    private func appendScalarUTF8(_ scalar: Unicode.Scalar, to out: inout [UInt8]) {
        out.append(contentsOf: Array(String(scalar).utf8))
    }
}

/// `JSONValue` 결정적 시리얼라이저(정렬 키·2-스페이스 들여쓰기). **수치는 lexeme verbatim**, 문자열은 최소
/// 이스케이프(`/`는 이스케이프하지 않음 — 이전 `.withoutEscapingSlashes` 동작 유지).
private enum JSONSerializer {
    static func string(_ value: JSONValue, indent: Int) -> String {
        switch value {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let lexeme): return lexeme
        case .string(let s): return "\"" + escape(s) + "\""
        case .array(let array):
            if array.isEmpty { return "[]" }
            let inner = String(repeating: "  ", count: indent + 1)
            let close = String(repeating: "  ", count: indent)
            let items = array.map { inner + string($0, indent: indent + 1) }
            return "[\n" + items.joined(separator: ",\n") + "\n" + close + "]"
        case .object(let object):
            if object.isEmpty { return "{}" }
            let inner = String(repeating: "  ", count: indent + 1)
            let close = String(repeating: "  ", count: indent)
            let items = object.keys.sorted().map { key in
                inner + "\"" + escape(key) + "\": " + string(object[key]!, indent: indent + 1)
            }
            return "{\n" + items.joined(separator: ",\n") + "\n" + close + "}"
        }
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count + 2)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }
}
