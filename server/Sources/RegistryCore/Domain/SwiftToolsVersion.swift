import Foundation

/// SwiftPM `// swift-tools-version:X` 버전. 매니페스트 alternate 정렬과 303 best-match의 **비교 키**로
/// 쓴다(저장·표시는 선언된 verbatim 문자열을 그대로 보존한다 — SE-0292 §4.3은 alternate의 `filename`이
/// 아카이브 내 실제 파일명과, `swift-tools-version` 속성이 선언값과 일치하도록 요구하므로 정규형 합성은
/// 정보를 손실한다).
///
/// `major[.minor[.patch]]`(1~3 컴포넌트, 선행 0 금지)를 파싱한다(`"5"` → 5.0.0, `"4.0"` → 4.0.0,
/// `"5.9.1"` → 5.9.1). 비교는 `(major, minor, patch)` 수치 전순서다(사전식 `"5.10" < "5.9"` 오류 회피).
public struct SwiftToolsVersion: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    /// 컴포넌트로 직접 구성한다(비음수).
    /// - Throws: 음수 컴포넌트 시 ``SwiftToolsVersionError``.
    public init(major: Int, minor: Int = 0, patch: Int = 0) throws {
        guard major >= 0, minor >= 0, patch >= 0 else {
            throw SwiftToolsVersionError.invalid("\(major).\(minor).\(patch)")
        }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// `major[.minor[.patch]]` 문자열을 파싱한다(1~3 컴포넌트, 선행 0 금지, 정수 컴포넌트만).
    /// - Throws: 형식 위반 시 ``SwiftToolsVersionError``.
    public init(_ raw: String) throws {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { throw SwiftToolsVersionError.invalid(raw) }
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
            minor: parts.count >= 2 ? try number(parts[1]) : 0,
            patch: parts.count == 3 ? try number(parts[2]) : 0
        )
    }

    /// `major.minor.patch` 전체 형태(디버깅·정렬 보조용 — 저장/표시에는 verbatim 선언값을 쓴다).
    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: SwiftToolsVersion, rhs: SwiftToolsVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// ``SwiftToolsVersion`` 파싱 실패 사유.
public enum SwiftToolsVersionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `major[.minor[.patch]]` 정수 형식(1~3 컴포넌트, 선행 0 금지)이 아니다.
    case invalid(String)

    public var description: String {
        switch self {
        case .invalid(let raw):
            return "유효하지 않은 swift-tools-version '\(raw)': major[.minor[.patch]] 정수(선행 0 금지)여야 합니다."
        }
    }
}
