import Foundation

/// 소스 저장소 URL과 그 **정규형(canonical)**.
///
/// 정규화 규칙(정본 — Phase 1 epic):
/// - `.git` 접미사 제거
/// - scp 유사 ssh 구문(`git@host:owner/repo`) 및 `ssh://`·`git://`·`http(s)://`를 모두 `https`로 정규화
/// - userinfo(`git@`) 제거, 기본/명시 포트 제거
/// - host·path 소문자화, 말미 슬래시 제거
///
/// 같은 정규형(`canonical`)을 가지면 **충돌**로 본다(레지스트리에서 한 저장소를 가리키는
/// 서로 다른 표기를 동일 매핑으로 수렴시키고, 유니크 제약으로 중복 등록을 거부하기 위함).
public struct RepositoryURL: Hashable, Sendable, Codable, CustomStringConvertible {
    /// 입력 원본(트림만 적용, 표시용).
    public let original: String
    /// 충돌 판정·유니크 제약에 쓰는 정규형 `https://host/path`.
    public let canonical: String

    /// 임의 저장소 URL 표기를 검증·정규화한다.
    /// - Throws: 빈 문자열·파싱 불가·host/path 누락 시 ``RepositoryURLError``.
    public init(_ raw: String) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RepositoryURLError.empty }
        self.original = trimmed
        self.canonical = try Self.canonicalize(trimmed)
    }

    public var description: String { canonical }

    /// 두 URL이 같은 저장소를 가리키는가(정규형 동일).
    public func conflicts(with other: RepositoryURL) -> Bool {
        canonical == other.canonical
    }

    // MARK: Equatable / Hashable (정규형 기준)

    public static func == (lhs: RepositoryURL, rhs: RepositoryURL) -> Bool {
        lhs.canonical == rhs.canonical
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(canonical)
    }

    // MARK: 정규화

    static func canonicalize(_ raw: String) throws -> String {
        let prepared = rewriteScpLikeIfNeeded(raw)

        guard let components = URLComponents(string: prepared) else {
            throw RepositoryURLError.unparsable(raw)
        }
        guard let host = components.host?.lowercased(), !host.isEmpty else {
            throw RepositoryURLError.missingHost(raw)
        }

        var path = components.percentEncodedPath.lowercased()
        path = stripTrailingSlashes(path)
        if path.hasSuffix(".git") { path.removeLast(4) }
        path = stripTrailingSlashes(path)
        guard path.count > 1, path.hasPrefix("/") else {
            throw RepositoryURLError.missingPath(raw)
        }

        return "https://\(host)\(path)"
    }

    /// scp 유사 구문(`[user@]host:owner/repo`, scheme 없음)을 `ssh://[user@]host/owner/repo`로 바꾼다.
    private static func rewriteScpLikeIfNeeded(_ raw: String) -> String {
        if raw.contains("://") { return raw }
        guard let colonIndex = raw.firstIndex(of: ":") else { return "https://\(raw)" }
        // host:path 형태 — 첫 콜론을 슬래시로 바꾸고 ssh 스킴을 붙인다.
        let host = raw[raw.startIndex..<colonIndex]
        let rest = raw[raw.index(after: colonIndex)...]
        return "ssh://\(host)/\(rest)"
    }

    private static func stripTrailingSlashes(_ value: String) -> String {
        var result = value
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(original)
    }
}

/// ``RepositoryURL`` 검증 실패 사유. 입력 원본을 메시지에 포함하되 시크릿은 담지 않는다.
public enum RepositoryURLError: Error, Equatable, Sendable, CustomStringConvertible {
    case empty
    case unparsable(String)
    case missingHost(String)
    case missingPath(String)

    public var description: String {
        switch self {
        case .empty:
            return "저장소 URL이 비어 있습니다."
        case .unparsable(let raw):
            return "저장소 URL을 파싱할 수 없습니다: '\(raw)'."
        case .missingHost(let raw):
            return "저장소 URL에 host가 없습니다: '\(raw)'."
        case .missingPath(let raw):
            return "저장소 URL에 경로(owner/repo)가 없습니다: '\(raw)'."
        }
    }
}
