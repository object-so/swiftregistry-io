/// 패키지 이름(예: `LinkedList`). SwiftPM 레지스트리 규약(SE-0292)을 따른다:
/// ASCII 알파뉴메릭으로 시작, 하이픈·언더스코어는 선두·말미·연속 불가, 1–100자, **대소문자 무시**.
///
/// 저장·비교에는 소문자 정규형(`value`)을 사용한다.
public struct PackageName: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    /// 소문자 정규형 값.
    public let value: String

    /// 임의 표기를 검증·정규화해 패키지 이름을 만든다.
    /// - Throws: 규칙 위반 시 ``PackageNameError/invalid(_:)``.
    public init(_ raw: String) throws {
        // ASCII 검증을 **소문자화 이전**에 수행한다(비-ASCII가 ASCII로 케이스 매핑되어
        // 정규형이 충돌하는 것을 막는다 — 자세한 근거는 ``Scope``).
        guard IdentifierRules.isValid(raw, separators: ["-", "_"], maxLength: 100) else {
            throw PackageNameError.invalid(raw)
        }
        self.value = raw.lowercased()
    }

    public var description: String { value }

    public static func < (lhs: PackageName, rhs: PackageName) -> Bool { lhs.value < rhs.value }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// ``PackageName`` 검증 실패 사유.
public enum PackageNameError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 이름 구문 규칙(알파뉴메릭 시작, 하이픈/언더스코어 제약, 1–100자)을 위반했다.
    case invalid(String)

    public var description: String {
        switch self {
        case .invalid(let raw):
            return "유효하지 않은 패키지 이름 '\(raw)': 알파뉴메릭으로 시작하고 하이픈·언더스코어는 선두·말미·연속이 아닌 1–100자여야 합니다."
        }
    }
}
