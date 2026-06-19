import Foundation

/// HTTP `Range` 헤더(단일 바이트 구간)를 파싱한다(RFC 7233). 보안상 민감한 파서라 입력을 엄격히
/// 검증한다: ASCII 숫자만, Int64 오버플로 방지(자릿수 제한), 잘못된 형식·다중 구간은 **무시**(200 전체),
/// 만족 불가는 416. SwiftPM은 보통 Range를 보내지 않으므로 단일 구간만 지원한다(다중 구간 → 200).
enum RegistryByteRange {
    enum Outcome: Equatable {
        /// Range 없음/무시(잘못된 형식·다중 구간 등) → 전체 200.
        case none
        /// 만족 가능한 단일 구간 → 206.
        case satisfiable(ByteRange)
        /// 만족 불가(start ≥ total, suffix 0) → 416.
        case unsatisfiable
    }

    /// `header`(`Range: ...`의 값)를 `total`(전체 바이트 수)에 대해 해석한다.
    static func parse(_ header: String?, total: Int64) -> Outcome {
        guard let header, total > 0, header.hasPrefix("bytes=") else { return .none }
        let spec = header.dropFirst("bytes=".count)
        // 다중 구간(콤마)은 지원하지 않음 → 무시(200).
        guard !spec.contains(",") else { return .none }
        guard let dash = spec.firstIndex(of: "-") else { return .none }
        let startToken = spec[spec.startIndex..<dash].trimmingCharacters(in: .whitespaces)
        let endToken = spec[spec.index(after: dash)...].trimmingCharacters(in: .whitespaces)

        if startToken.isEmpty {
            // suffix 구간: bytes=-N (마지막 N 바이트). N 없음 → 무시; N==0 → 만족 불가.
            guard !endToken.isEmpty, let suffix = nonNegativeInt(endToken) else { return .none }
            guard suffix > 0 else { return .unsatisfiable }
            let start = max(0, total - suffix)
            return .satisfiable(ByteRange(start: start, end: total - 1))
        }
        guard let start = nonNegativeInt(startToken) else { return .none }
        if endToken.isEmpty {
            // bytes=start- (EOF까지). start ≥ total → 만족 불가.
            guard start < total else { return .unsatisfiable }
            return .satisfiable(ByteRange(start: start, end: total - 1))
        }
        guard let end = nonNegativeInt(endToken) else { return .none }
        guard start <= end else { return .none }            // 역전된 구간 → 무시.
        guard start < total else { return .unsatisfiable }
        return .satisfiable(ByteRange(start: start, end: min(end, total - 1)))   // end는 EOF로 clamp.
    }

    /// ASCII 숫자열을 Int64로 파싱한다. 음수·비숫자·오버플로(18자리 초과)는 nil.
    private static func nonNegativeInt(_ string: String) -> Int64? {
        guard !string.isEmpty, string.count <= 18, string.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int64(string)
    }
}
