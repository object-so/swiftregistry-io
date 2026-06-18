/// SwiftPM 레지스트리 패키지 식별자 `{scope}.{name}`(예: `mona.LinkedList`).
///
/// 정규형은 소문자 `scope`·`name`을 점으로 결합한 문자열이다. scope/name 모두 점(`.`)을
/// 허용 문자로 포함하지 않으므로, 식별자 문자열은 **정확히 하나의 점**으로 두 부분으로 나뉜다.
public struct PackageIdentifier: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let scope: Scope
    public let name: PackageName

    public init(scope: Scope, name: PackageName) {
        self.scope = scope
        self.name = name
    }

    /// `"scope.name"` 문자열을 파싱·검증한다.
    /// - Throws: 점이 정확히 1개가 아니면 ``PackageIdentifierError/invalidFormat(_:)``,
    ///   scope/name 위반 시 각각 ``ScopeError``·``PackageNameError``.
    public init(_ raw: String) throws {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            throw PackageIdentifierError.invalidFormat(raw)
        }
        self.scope = try Scope(String(parts[0]))
        self.name = try PackageName(String(parts[1]))
    }

    /// 정규형 문자열 `scope.name`.
    public var value: String { "\(scope.value).\(name.value)" }

    public var description: String { value }

    public static func < (lhs: PackageIdentifier, rhs: PackageIdentifier) -> Bool {
        if lhs.scope != rhs.scope { return lhs.scope < rhs.scope }
        return lhs.name < rhs.name
    }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// ``PackageIdentifier`` 검증 실패 사유.
public enum PackageIdentifierError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `{scope}.{name}` 형태가 아니다(점이 정확히 1개가 아님).
    case invalidFormat(String)

    public var description: String {
        switch self {
        case .invalidFormat(let raw):
            return "유효하지 않은 패키지 식별자 '\(raw)': '{scope}.{name}' 형태(점 1개)여야 합니다."
        }
    }
}
