import Foundation

/// [Semantic Versioning 2.0.0](https://semver.org)을 따르는 버전.
///
/// `major.minor.patch[-prerelease][+build]` 형태를 파싱·비교·정렬한다.
/// 우선순위(precedence) 비교 규칙:
/// 1. major·minor·patch를 수치로 비교한다.
/// 2. prerelease가 있는 버전은 같은 코어의 정식 릴리스보다 **낮다**(`1.0.0-rc < 1.0.0`).
/// 3. prerelease 식별자는 좌→우로 비교한다: 수치끼리는 수치 비교, 그 외에는 ASCII 사전식,
///    수치 식별자는 비수치 식별자보다 항상 낮다. 모두 같으면 식별자 개수가 많은 쪽이 높다.
/// 4. **build 메타데이터는 우선순위에 영향을 주지 않는다.**
///
/// `==`/`hash`는 SemVer 우선순위 의미(=build 메타데이터 무시)를 따른다. 따라서
/// `1.0.0+a == 1.0.0+b`이며, 정렬과 동등성이 일관된다.
public struct SemanticVersion: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [PrereleaseIdentifier]
    public let buildMetadata: [String]

    public init(
        major: Int,
        minor: Int,
        patch: Int,
        prerelease: [PrereleaseIdentifier] = [],
        buildMetadata: [String] = []
    ) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
        self.buildMetadata = buildMetadata
    }

    /// SemVer 문자열을 파싱한다(`v` 접두사는 허용하지 않는다 — 호출자가 벗겨서 전달).
    /// - Throws: 규칙 위반 시 ``SemanticVersionError``.
    public init(_ raw: String) throws {
        // build 메타데이터 분리(첫 '+').
        let buildSplit = raw.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        let coreAndPre = String(buildSplit[0])
        let build: [String]
        if buildSplit.count == 2 {
            build = try Self.parseDotIdentifiers(String(buildSplit[1]), kind: .build, source: raw)
        } else {
            build = []
        }

        // prerelease 분리(코어 뒤 첫 '-').
        let preSplit = coreAndPre.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = String(preSplit[0])
        let prereleaseIdentifiers: [PrereleaseIdentifier]
        if preSplit.count == 2 {
            let raws = try Self.parseDotIdentifiers(String(preSplit[1]), kind: .prerelease, source: raw)
            prereleaseIdentifiers = try raws.map { try PrereleaseIdentifier($0, source: raw) }
        } else {
            prereleaseIdentifiers = []
        }

        // 코어: 정확히 3개의 비음수 정수, 선행 0 금지.
        let coreParts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard coreParts.count == 3 else { throw SemanticVersionError.invalidCore(raw) }
        let numbers = try coreParts.map { try Self.parseNumericCore(String($0), source: raw) }

        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers[2]
        self.prerelease = prereleaseIdentifiers
        self.buildMetadata = build
    }

    public var description: String {
        var result = "\(major).\(minor).\(patch)"
        if !prerelease.isEmpty {
            result += "-" + prerelease.map(\.stringValue).joined(separator: ".")
        }
        if !buildMetadata.isEmpty {
            result += "+" + buildMetadata.joined(separator: ".")
        }
        return result
    }

    // MARK: Equatable / Hashable (precedence 기준 — build 무시)

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        lhs.major == rhs.major && lhs.minor == rhs.minor && lhs.patch == rhs.patch
            && lhs.prerelease == rhs.prerelease
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(major)
        hasher.combine(minor)
        hasher.combine(patch)
        hasher.combine(prerelease)
    }

    // MARK: Comparable (SemVer precedence)

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        return comparePrerelease(lhs.prerelease, rhs.prerelease) == .orderedAscending
    }

    /// prerelease 목록 우선순위 비교. 빈 목록(정식 릴리스)은 비어 있지 않은 쪽보다 높다.
    private static func comparePrerelease(
        _ lhs: [PrereleaseIdentifier],
        _ rhs: [PrereleaseIdentifier]
    ) -> ComparisonResult {
        switch (lhs.isEmpty, rhs.isEmpty) {
        case (true, true): return .orderedSame
        case (true, false): return .orderedDescending  // 정식 릴리스 > prerelease
        case (false, true): return .orderedAscending
        case (false, false): break
        }
        for (left, right) in zip(lhs, rhs) {
            let result = left.compare(to: right)
            if result != .orderedSame { return result }
        }
        if lhs.count == rhs.count { return .orderedSame }
        return lhs.count < rhs.count ? .orderedAscending : .orderedDescending
    }

    // MARK: 파싱 헬퍼

    private enum IdentifierKind { case prerelease, build }

    private static func parseDotIdentifiers(
        _ value: String,
        kind: IdentifierKind,
        source: String
    ) throws -> [String] {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        // 빈 식별자(연속 점·선두·말미 점) 금지.
        guard !parts.contains(where: \.isEmpty) else {
            throw kind == .prerelease
                ? SemanticVersionError.invalidPrerelease(source)
                : SemanticVersionError.invalidBuildMetadata(source)
        }
        // build/prerelease 식별자 문자 집합: [0-9A-Za-z-].
        for part in parts where !part.allSatisfy(Self.isIdentifierCharacter) {
            throw kind == .prerelease
                ? SemanticVersionError.invalidPrerelease(source)
                : SemanticVersionError.invalidBuildMetadata(source)
        }
        return parts
    }

    private static func parseNumericCore(_ value: String, source: String) throws -> Int {
        guard !value.isEmpty, value.allSatisfy(\.isNumber), value.allSatisfy(\.isASCII) else {
            throw SemanticVersionError.invalidCore(source)
        }
        // 선행 0 금지("0"은 허용).
        if value.count > 1 && value.first == "0" {
            throw SemanticVersionError.invalidCore(source)
        }
        guard let number = Int(value) else { throw SemanticVersionError.invalidCore(source) }
        return number
    }

    static func isIdentifierCharacter(_ character: Character) -> Bool {
        character == "-" || (character.isASCII && (character.isLetter || character.isNumber))
    }
}

/// SemVer prerelease 식별자. 전부 숫자면 수치(numeric), 아니면 알파뉴메릭(alphanumeric)이다.
public enum PrereleaseIdentifier: Hashable, Sendable {
    case numeric(Int)
    case alphanumeric(String)

    /// 식별자 문자열을 분류해 만든다. 수치 식별자는 선행 0을 금지한다(SemVer 규칙).
    init(_ raw: String, source: String) throws {
        if raw.allSatisfy(\.isNumber) && raw.allSatisfy(\.isASCII) {
            if raw.count > 1 && raw.first == "0" {
                throw SemanticVersionError.invalidPrerelease(source)
            }
            guard let number = Int(raw) else {
                throw SemanticVersionError.invalidPrerelease(source)
            }
            self = .numeric(number)
        } else {
            self = .alphanumeric(raw)
        }
    }

    var stringValue: String {
        switch self {
        case .numeric(let number): return String(number)
        case .alphanumeric(let text): return text
        }
    }

    /// SemVer 우선순위: 수치 < 알파뉴메릭, 수치끼리 수치 비교, 알파뉴메릭끼리 ASCII 사전식.
    func compare(to other: PrereleaseIdentifier) -> ComparisonResult {
        switch (self, other) {
        case (.numeric(let lhs), .numeric(let rhs)):
            if lhs == rhs { return .orderedSame }
            return lhs < rhs ? .orderedAscending : .orderedDescending
        case (.alphanumeric(let lhs), .alphanumeric(let rhs)):
            if lhs == rhs { return .orderedSame }
            return lhs < rhs ? .orderedAscending : .orderedDescending
        case (.numeric, .alphanumeric):
            return .orderedAscending
        case (.alphanumeric, .numeric):
            return .orderedDescending
        }
    }
}

extension SemanticVersion {
    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// ``SemanticVersion`` 파싱 실패 사유.
public enum SemanticVersionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `major.minor.patch` 코어가 비음수 정수 3개(선행 0 금지)가 아니다.
    case invalidCore(String)
    /// prerelease 식별자 구문 위반(빈 식별자, 허용 외 문자, 수치 선행 0).
    case invalidPrerelease(String)
    /// build 메타데이터 구문 위반(빈 식별자, 허용 외 문자).
    case invalidBuildMetadata(String)

    public var description: String {
        switch self {
        case .invalidCore(let raw):
            return "유효하지 않은 SemVer 코어 '\(raw)': major.minor.patch는 선행 0 없는 비음수 정수여야 합니다."
        case .invalidPrerelease(let raw):
            return "유효하지 않은 SemVer prerelease '\(raw)': [0-9A-Za-z-] 식별자(빈 식별자·수치 선행 0 금지)여야 합니다."
        case .invalidBuildMetadata(let raw):
            return "유효하지 않은 SemVer build 메타데이터 '\(raw)': [0-9A-Za-z-] 식별자여야 합니다."
        }
    }
}
