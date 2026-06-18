import Foundation

/// [Semantic Versioning 2.0.0](https://semver.org)을 따르는 버전.
///
/// `major.minor.patch[-prerelease][+build]` 형태를 파싱·비교·정렬한다.
/// 우선순위(precedence) 비교 규칙(`<`):
/// 1. major·minor·patch를 수치로 비교한다.
/// 2. prerelease가 있는 버전은 같은 코어의 정식 릴리스보다 **낮다**(`1.0.0-rc < 1.0.0`).
/// 3. prerelease 식별자는 좌→우로 비교한다: 수치끼리는 수치 비교, 그 외에는 ASCII 사전식,
///    수치 식별자는 비수치 식별자보다 항상 낮다. 모두 같으면 식별자 개수가 많은 쪽이 높다.
/// 4. **build 메타데이터는 우선순위(`<`)에 영향을 주지 않는다.**
///
/// 동등성/해시(`==`/`hash`)는 **build 메타데이터를 포함한 전체 식별자**를 기준으로 한다.
/// 따라서 `1.0.0+ios`와 `1.0.0+linux`는 우선순위는 같지만(`!(a<b) && !(b<a)`) 서로 다른
/// 릴리스로 취급된다(Set/딕셔너리/릴리스 유니크 검사에서 분리). 순수 우선순위 동치가 필요하면
/// `hasSamePrecedence(as:)`를 사용한다.
public struct SemanticVersion: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [PrereleaseIdentifier]
    public let buildMetadata: [String]

    /// 컴포넌트로 직접 구성한다. 문자열 파서와 동일한 SemVer 불변식을 강제한다.
    /// - Throws: 코어 음수·prerelease/build 식별자 규칙 위반 시 ``SemanticVersionError``.
    public init(
        major: Int,
        minor: Int,
        patch: Int,
        prerelease: [PrereleaseIdentifier] = [],
        buildMetadata: [String] = []
    ) throws {
        guard major >= 0, minor >= 0, patch >= 0 else {
            throw SemanticVersionError.invalidCore("\(major).\(minor).\(patch)")
        }
        for identifier in prerelease {
            guard identifier.isValid else {
                throw SemanticVersionError.invalidPrerelease(identifier.stringValue)
            }
        }
        for build in buildMetadata {
            guard !build.isEmpty, build.allSatisfy(Self.isIdentifierCharacter) else {
                throw SemanticVersionError.invalidBuildMetadata(build)
            }
        }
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

    // MARK: Equatable / Hashable (전체 식별자 — build 포함)

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        lhs.major == rhs.major && lhs.minor == rhs.minor && lhs.patch == rhs.patch
            && lhs.prerelease == rhs.prerelease && lhs.buildMetadata == rhs.buildMetadata
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(major)
        hasher.combine(minor)
        hasher.combine(patch)
        hasher.combine(prerelease)
        hasher.combine(buildMetadata)
    }

    // MARK: Comparable (SemVer precedence — build 무시)

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        let prereleaseOrder = comparePrerelease(lhs.prerelease, rhs.prerelease)
        if prereleaseOrder != .orderedSame { return prereleaseOrder == .orderedAscending }
        // 같은 SemVer 우선순위에서 build 메타데이터로 **결정적 타이브레이커**를 둔다. `==`가 build를
        // 포함하므로(식별자 동등성), `<`에도 build 순서를 두어 Comparable 전순서 계약을 유지한다
        // (그렇지 않으면 `1.0.0+ios`·`1.0.0+linux`가 `!=`이면서 어느 쪽도 `<`가 아니게 됨).
        // 순수 SemVer 우선순위 동치는 ``hasSamePrecedence(as:)``로 제공한다.
        return compareBuildMetadata(lhs.buildMetadata, rhs.buildMetadata) == .orderedAscending
    }

    /// build 메타데이터 식별자 목록의 결정적(전순서) 비교: 좌→우 사전식, 그다음 개수.
    private static func compareBuildMetadata(_ lhs: [String], _ rhs: [String]) -> ComparisonResult {
        for (left, right) in zip(lhs, rhs) where left != right {
            return left < right ? .orderedAscending : .orderedDescending
        }
        if lhs.count == rhs.count { return .orderedSame }
        return lhs.count < rhs.count ? .orderedAscending : .orderedDescending
    }

    /// build 메타데이터를 무시한 SemVer 우선순위 동치 여부.
    public func hasSamePrecedence(as other: SemanticVersion) -> Bool {
        major == other.major && minor == other.minor && patch == other.patch
            && Self.comparePrerelease(prerelease, other.prerelease) == .orderedSame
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

    /// 코어(major/minor/patch) 정수 파싱. SwiftPM `Version`과 동일하게 `Int`로 표현하므로
    /// `Int.max`를 넘는 비현실적 코어는 거부한다(크래시 없이 fail-safe).
    private static func parseNumericCore(_ value: String, source: String) throws -> Int {
        guard !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }) else {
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

    /// 선행 0 없는 ASCII 숫자열인지(수치 식별자 정규형).
    static func isCanonicalNumericIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return !(value.count > 1 && value.first == "0")
    }
}

/// SemVer prerelease 식별자. 전부 숫자면 수치(numeric), 아니면 알파뉴메릭(alphanumeric)이다.
///
/// 수치 식별자는 **선행 0 없는 숫자열**로 보관해 `Int.max`를 넘는 대형 식별자도 손실 없이
/// 표현·비교한다(임의 정밀도). 비교는 자리수 → 사전식 순(선행 0이 없으므로 정확).
public enum PrereleaseIdentifier: Hashable, Sendable {
    case numeric(String)
    case alphanumeric(String)

    /// 식별자 문자열을 분류해 만든다. 수치 식별자는 선행 0을 금지한다(SemVer 규칙).
    init(_ raw: String, source: String) throws {
        if !raw.isEmpty && raw.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard SemanticVersion.isCanonicalNumericIdentifier(raw) else {
                throw SemanticVersionError.invalidPrerelease(source)
            }
            self = .numeric(raw)
        } else {
            self = .alphanumeric(raw)
        }
    }

    var stringValue: String {
        switch self {
        case .numeric(let digits): return digits
        case .alphanumeric(let text): return text
        }
    }

    /// 멤버 직접 구성(`.numeric`/`.alphanumeric`) 시 SemVer 식별자 불변식 충족 여부.
    var isValid: Bool {
        switch self {
        case .numeric(let digits):
            return SemanticVersion.isCanonicalNumericIdentifier(digits)
        case .alphanumeric(let text):
            // 비어 있지 않고, 식별자 문자만 포함하며, 전부 숫자면 안 된다(그건 numeric이어야 함).
            return !text.isEmpty
                && text.allSatisfy(SemanticVersion.isIdentifierCharacter)
                && !text.allSatisfy({ $0.isASCII && $0.isNumber })
        }
    }

    /// SemVer 우선순위: 수치 < 알파뉴메릭, 수치끼리 임의정밀도 수치 비교, 알파뉴메릭끼리 ASCII 사전식.
    func compare(to other: PrereleaseIdentifier) -> ComparisonResult {
        switch (self, other) {
        case (.numeric(let lhs), .numeric(let rhs)):
            return Self.compareNumeric(lhs, rhs)
        case (.alphanumeric(let lhs), .alphanumeric(let rhs)):
            if lhs == rhs { return .orderedSame }
            return lhs < rhs ? .orderedAscending : .orderedDescending
        case (.numeric, .alphanumeric):
            return .orderedAscending
        case (.alphanumeric, .numeric):
            return .orderedDescending
        }
    }

    /// 선행 0 없는 두 숫자열의 수치 비교(자리수 → 사전식).
    private static func compareNumeric(_ lhs: String, _ rhs: String) -> ComparisonResult {
        if lhs.count != rhs.count { return lhs.count < rhs.count ? .orderedAscending : .orderedDescending }
        if lhs == rhs { return .orderedSame }
        return lhs < rhs ? .orderedAscending : .orderedDescending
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

/// ``SemanticVersion`` 파싱·구성 실패 사유.
public enum SemanticVersionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `major.minor.patch` 코어가 비음수 정수 3개(선행 0 금지, `Int` 범위)가 아니다.
    case invalidCore(String)
    /// prerelease 식별자 구문 위반(빈 식별자, 허용 외 문자, 수치 선행 0, 잘못된 분류).
    case invalidPrerelease(String)
    /// build 메타데이터 구문 위반(빈 식별자, 허용 외 문자).
    case invalidBuildMetadata(String)

    public var description: String {
        switch self {
        case .invalidCore(let raw):
            return "유효하지 않은 SemVer 코어 '\(raw)': major.minor.patch는 선행 0 없는 비음수 정수(Int 범위)여야 합니다."
        case .invalidPrerelease(let raw):
            return "유효하지 않은 SemVer prerelease '\(raw)': [0-9A-Za-z-] 식별자(빈 식별자·수치 선행 0 금지)여야 합니다."
        case .invalidBuildMetadata(let raw):
            return "유효하지 않은 SemVer build 메타데이터 '\(raw)': [0-9A-Za-z-] 식별자여야 합니다."
        }
    }
}
