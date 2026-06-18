/// 패키지 스코프(예: `mona`). SwiftPM 레지스트리 규약(SE-0292)을 따른다:
/// ASCII 알파뉴메릭으로 시작, 하이픈은 선두·말미·연속 불가, 1–39자, **대소문자 무시**.
///
/// 저장·비교에는 소문자 정규형(`value`)을 사용한다. 같은 스코프의 대소문자만 다른 표기는
/// 동일한 정규형으로 수렴하므로 유니크 제약/충돌 판정이 일관된다.
public struct Scope: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    /// 소문자 정규형 값.
    public let value: String

    /// 임의 표기를 검증·정규화해 스코프를 만든다.
    /// - Throws: 규칙 위반 시 ``ScopeError/invalid(_:)``.
    public init(_ raw: String) throws {
        // ASCII 검증을 **소문자화 이전**에 수행한다. 유니코드 케이스 폴딩은 비-ASCII 문자를
        // ASCII로 매핑할 수 있어(예: Kelvin 기호 `K`(U+212A) → `k`), 소문자화 후 검증하면
        // 비-ASCII 입력이 통과해 정규형이 충돌할 수 있다.
        guard IdentifierRules.isValid(raw, separators: ["-"], maxLength: 39) else {
            throw ScopeError.invalid(raw)
        }
        self.value = raw.lowercased()
    }

    public var description: String { value }

    public static func < (lhs: Scope, rhs: Scope) -> Bool { lhs.value < rhs.value }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// ``Scope`` 검증 실패 사유.
public enum ScopeError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 스코프 구문 규칙(알파뉴메릭 시작, 하이픈 제약, 1–39자)을 위반했다.
    case invalid(String)

    public var description: String {
        switch self {
        case .invalid(let raw):
            return "유효하지 않은 스코프 '\(raw)': 알파뉴메릭으로 시작하고 하이픈은 선두·말미·연속이 아닌 1–39자여야 합니다."
        }
    }
}
