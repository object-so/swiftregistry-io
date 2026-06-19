import Foundation

/// SwiftPM `// swift-tools-version:X` 버전. 매니페스트 alternate 정렬과 303 best-match의 **비교 키**로
/// 쓴다(저장·표시는 선언된 verbatim 문자열을 그대로 보존한다 — SE-0292 §4.3은 alternate의 `filename`이
/// 아카이브 내 실제 파일명과, `swift-tools-version` 속성이 선언값과 일치하도록 요구하므로 정규형 합성은
/// 정보를 손실한다).
///
/// 선언 형식은 `major.minor[.patch]`(2~3 컴포넌트, 선행 0 금지)다 — SwiftPM `// swift-tools-version:`
/// 선언값은 최소 major.minor를 요구한다(bare major "5"는 파일명 토큰 `Package@swift-5.swift`에서만
/// 유효하며 선언값으로는 무효). `"4.0"` → 4.0.0, `"5.9.1"` → 5.9.1. 비교는 `(major, minor, patch)`
/// 수치 전순서다(사전식 `"5.10" < "5.9"` 오류 회피).
public struct SwiftToolsVersion: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    /// 컴포넌트로 직접 구성한다(비음수).
    /// - Throws: 음수 컴포넌트 시 ``SwiftToolsVersionError``.
    public init(major: Int, minor: Int, patch: Int = 0) throws {
        guard major >= 0, minor >= 0, patch >= 0 else {
            throw SwiftToolsVersionError.invalid("\(major).\(minor).\(patch)")
        }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// `major.minor[.patch]` 문자열을 파싱한다(2~3 컴포넌트, 선행 0 금지, 정수 컴포넌트만).
    /// - Throws: 형식 위반 시 ``SwiftToolsVersionError``.
    public init(_ raw: String) throws {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { throw SwiftToolsVersionError.invalid(raw) }
        func number(_ s: Substring) throws -> Int {
            guard !s.isEmpty, s.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                throw SwiftToolsVersionError.invalid(raw)
            }
            if s.count > 1, s.first == "0" { throw SwiftToolsVersionError.invalid(raw) }  // 선행 0 금지
            guard let value = Int(s) else { throw SwiftToolsVersionError.invalid(raw) }
            return value
        }
        try self.init(
            major: try number(parts[0]),
            minor: try number(parts[1]),
            patch: parts.count == 3 ? try number(parts[2]) : 0
        )
    }

    /// 매니페스트 본문 **첫 줄의 선두** `// swift-tools-version:<X>` 디렉티브에서 버전 토큰을 추출한다
    /// (선두 공백만 허용; 대소문자·콜론 주변 공백 관대). SwiftPM은 이 디렉티브가 첫 줄 선두 주석일 것을
    /// 요구하므로, 줄 중간에 등장하는 텍스트(`import X // swift-tools-version:5.9`)는 매칭하지 않는다.
    /// 추출 실패 시 nil.
    public static func declaredToken(inFirstLineOf content: String) -> String? {
        let firstLine = content.prefix { $0 != "\n" && $0 != "\r" }
        var rest = Substring(firstLine).drop { $0 == " " || $0 == "\t" }   // 선두 공백
        guard rest.hasPrefix("//") else { return nil }                      // 선두 주석에 앵커
        rest = rest.dropFirst(2).drop { $0 == " " || $0 == "\t" }
        let marker = "swift-tools-version"
        guard rest.lowercased().hasPrefix(marker) else { return nil }
        rest = rest.dropFirst(marker.count).drop { $0 == " " || $0 == "\t" }
        guard rest.first == ":" else { return nil }
        rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
        let token = rest.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard !token.isEmpty else { return nil }
        // 토큰 뒤에는 유효 구분자만 와야 한다(EOL·공백·`;`). `5.9abc` 같은 오타는 거부.
        let after = rest.dropFirst(token.count)
        guard after.isEmpty || after.first == " " || after.first == "\t" || after.first == ";" else { return nil }
        return String(token)
    }

    /// 파일명 토큰(`Package@swift-<token>.swift`의 `<token>`)을 비교용 버전으로 파싱한다. 파일명에서는
    /// **bare major**가 허용되므로(예: `Package@swift-4.swift`의 "4" = 4.0) 1~3 컴포넌트를 받아
    /// 누락 컴포넌트를 0으로 채운다. 선언 tools-version(2~3 컴포넌트)과 의미 비교에 쓴다.
    public static func fromFilenameToken(_ raw: String) -> SwiftToolsVersion? {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        func number(_ s: Substring) -> Int? {
            guard !s.isEmpty, s.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            if s.count > 1, s.first == "0" { return nil }
            return Int(s)
        }
        guard let major = number(parts[0]) else { return nil }
        let minor = parts.count >= 2 ? number(parts[1]) : 0
        let patch = parts.count == 3 ? number(parts[2]) : 0
        guard let minor, let patch else { return nil }
        return try? SwiftToolsVersion(major: major, minor: minor, patch: patch)
    }

    /// `major.minor.patch` 전체 형태(디버깅·정렬 보조용 — 저장/표시에는 verbatim 선언값을 쓴다).
    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: SwiftToolsVersion, rhs: SwiftToolsVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// ``SwiftToolsVersion`` 파싱 실패 사유.
public enum SwiftToolsVersionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `major.minor[.patch]` 정수 형식(2~3 컴포넌트, 선행 0 금지)이 아니다.
    case invalid(String)

    public var description: String {
        switch self {
        case .invalid(let raw):
            return "유효하지 않은 swift-tools-version '\(raw)': major.minor[.patch] 정수(선행 0 금지)여야 합니다."
        }
    }
}
