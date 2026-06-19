import Foundation

/// SwiftPM `// swift-tools-version:X` 버전(매니페스트 alternate·303 fallback 키).
///
/// `major.minor[.patch]`를 파싱해 **정규형**으로 다룬다. 정규형은 patch가 0이면 `major.minor`,
/// 아니면 `major.minor.patch`다 — 따라서 `"5.9"`와 `"5.9.0"`은 같은 정규형 `"5.9"`로 수렴한다.
/// 저장·파일명·`swift-version` Link 속성·303 best-match가 모두 이 단일 정규형을 쓰므로
/// alternate 정렬과 redirect 타깃이 결정적이다(`ManifestDocument`의 DB CHECK도 `.0` patch를 거부).
///
/// 비교는 `(major, minor, patch)` 수치 전순서다(사전식 `"5.10" < "5.9"` 오류를 피한다).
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

    /// `major.minor[.patch]` 문자열을 파싱한다(선행 0 금지, 정수 컴포넌트만).
    /// - Throws: 형식 위반 시 ``SwiftToolsVersionError``.
    public init(_ raw: String) throws {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { throw SwiftToolsVersionError.invalid(raw) }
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

    /// 정규형 문자열: patch가 0이면 `major.minor`, 아니면 `major.minor.patch`.
    public var description: String {
        patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SwiftToolsVersion, rhs: SwiftToolsVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// ``SwiftToolsVersion`` 파싱 실패 사유.
public enum SwiftToolsVersionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `major.minor[.patch]` 정수 형식(선행 0 금지)이 아니다.
    case invalid(String)

    public var description: String {
        switch self {
        case .invalid(let raw):
            return "유효하지 않은 swift-tools-version '\(raw)': major.minor[.patch] 정수(선행 0 금지)여야 합니다."
        }
    }
}
