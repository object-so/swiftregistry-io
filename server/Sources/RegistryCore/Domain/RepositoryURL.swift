import Foundation

/// 소스 저장소 URL의 **정규형(canonical)**.
///
/// 정규화 규칙(정본 — Phase 1 epic):
/// - 지원 스킴: `https`·`http`·`ssh`·`git` 및 scp 유사 ssh(`git@host:owner/repo`). 그 외 스킴은 거부.
/// - scp 유사/`ssh://`/`git://`/`http`를 모두 `https` 정규형으로 수렴.
/// - `.git` 접미사 제거, userinfo(자격증명) 제거, 경로 퍼센트 이스케이프 디코드, host·path 소문자화,
///   말미 슬래시 제거. **비표준 포트는 보존**(기본 포트만 생략).
///
/// **보안:** 정규형은 userinfo를 제거하므로 토큰이 섞인 입력(`https://token@host/...`)도 토큰이
/// 새지 않는다. password를 가진 URL은 거부한다. 원본 입력 문자열은 보관하지 않는다(누출 표면 제거).
///
/// 같은 정규형(`canonical`)을 가지면 **충돌**로 본다(서로 다른 표기를 한 저장소로 수렴, 유니크
/// 제약으로 중복 등록 거부).
public struct RepositoryURL: Hashable, Sendable, Codable, CustomStringConvertible {
    /// 충돌 판정·유니크 제약에 쓰는 정규형 `https://host[:port]/path`.
    public let canonical: String

    /// 임의 저장소 URL 표기를 검증·정규화한다.
    /// - Throws: 빈 문자열·파싱 불가·미지원 스킴·자격증명 포함·host/path 누락 시 ``RepositoryURLError``.
    public init(_ raw: String) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RepositoryURLError.empty }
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

    /// 스킴별 기본 포트(정규형에서 생략).
    private static let defaultPorts: [String: Int] = ["https": 443, "http": 80, "ssh": 22, "git": 9418]
    private static let supportedSchemes: Set<String> = ["https", "http", "ssh", "git"]

    static func canonicalize(_ input: String) throws -> String {
        let prepared = rewriteScpLike(input)

        guard let components = URLComponents(string: prepared),
              let scheme = components.scheme?.lowercased() else {
            throw RepositoryURLError.unparsable(input)
        }
        guard Self.supportedSchemes.contains(scheme) else {
            throw RepositoryURLError.unsupportedScheme(input)
        }
        // password를 가진 URL은 자격증명 누출 위험이 있어 거부한다(ssh의 `git@`처럼 user만 있는 건 허용).
        guard components.password == nil else {
            throw RepositoryURLError.credentialsNotAllowed
        }
        guard let host = components.host?.lowercased(), !host.isEmpty else {
            throw RepositoryURLError.missingHost(input)
        }

        // 경로는 **디코드된** 형태(`components.path`)를 쓴다. percentEncodedPath는 unreserved
        // 이스케이프(`%2D`→`-`)를 남겨 동등한 URL이 다른 정규형을 갖게 한다.
        var path = components.path.lowercased()
        path = stripTrailingSlashes(path)
        if path.hasSuffix(".git") { path.removeLast(4) }
        path = stripTrailingSlashes(path)
        guard path.count > 1, path.hasPrefix("/") else {
            throw RepositoryURLError.missingPath(input)
        }

        // 비표준 포트는 보존(엔터프라이즈 Git 서버 구분). 기본 포트만 생략.
        var authority = host
        if let port = components.port, port != Self.defaultPorts[scheme] {
            authority += ":\(port)"
        }

        return "https://\(authority)\(path)"
    }

    /// scp 유사 콜론(`[user@]host:owner/repo`)을 슬래시 경로로 바꿔 `URLComponents`가 파싱 가능하게 한다.
    /// `scheme://[user@]host:owner/repo`(예: `ssh://git@github.com:mona/LinkedList.git`)도 처리한다.
    /// 콜론 뒤가 숫자로만 이뤄지면 실제 포트로 보고 건드리지 않는다.
    private static func rewriteScpLike(_ raw: String) -> String {
        if let schemeRange = raw.range(of: "://") {
            let scheme = raw[..<schemeRange.lowerBound]
            let afterScheme = String(raw[schemeRange.upperBound...])
            if let rewritten = rewriteAuthorityColon(afterScheme) {
                return "\(scheme)://\(rewritten)"
            }
            return raw
        }
        if let rewritten = rewriteAuthorityColon(raw) {
            return "ssh://\(rewritten)"
        }
        return "https://\(raw)"
    }

    /// authority의 scp 콜론(`host:path`)을 `host/path`로 바꾼다. 콜론이 없거나 콜론 뒤가
    /// 숫자(포트)면 `nil`(변경 없음)을 반환한다.
    private static func rewriteAuthorityColon(_ value: String) -> String? {
        let slashIndex = value.firstIndex(of: "/")
        let authority = slashIndex.map { String(value[..<$0]) } ?? value
        let rest = slashIndex.map { String(value[$0...]) } ?? ""

        // userinfo와 host를 분리한다. scp 콜론(`host:path`)은 host 부분에만 있으므로,
        // userinfo의 `user:password` 콜론을 scp 콜론으로 오인하지 않게 마지막 `@` 뒤에서만 찾는다.
        let userinfo: Substring
        let hostPart: Substring
        if let atIndex = authority.lastIndex(of: "@") {
            userinfo = authority[...atIndex]  // 끝의 `@` 포함
            hostPart = authority[authority.index(after: atIndex)...]
        } else {
            userinfo = ""
            hostPart = Substring(authority)
        }

        guard let colonIndex = hostPart.firstIndex(of: ":") else { return nil }
        let hostBeforeColon = hostPart[..<colonIndex]
        let afterColon = hostPart[hostPart.index(after: colonIndex)...]
        // 콜론 뒤가 (비어 있지 않고) 전부 숫자면 실제 포트 → scp 아님.
        if !afterColon.isEmpty && afterColon.allSatisfy({ $0.isASCII && $0.isNumber }) {
            return nil
        }
        // scp로 볼 근거가 있어야 한다(없으면 `scheme:opaque`로 보고 건드리지 않아 후속 파싱에서
        // 거부되게 한다): userinfo 존재 · host에 점(도메인) · 경로 슬래시 존재.
        let looksLikeScp = !userinfo.isEmpty || hostBeforeColon.contains(".") || rest.hasPrefix("/")
        guard looksLikeScp else { return nil }
        return "\(userinfo)\(hostBeforeColon)/\(afterColon)\(rest)"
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
        try container.encode(canonical)
    }
}

/// ``RepositoryURL`` 검증 실패 사유. 입력을 메시지에 포함하되 자격증명은 담지 않는다.
public enum RepositoryURLError: Error, Equatable, Sendable, CustomStringConvertible {
    case empty
    case unparsable(String)
    case unsupportedScheme(String)
    /// password를 가진 URL(자격증명 누출 위험).
    case credentialsNotAllowed
    case missingHost(String)
    case missingPath(String)

    public var description: String {
        switch self {
        case .empty:
            return "저장소 URL이 비어 있습니다."
        case .unparsable(let raw):
            return "저장소 URL을 파싱할 수 없습니다: '\(raw)'."
        case .unsupportedScheme(let raw):
            return "지원하지 않는 저장소 URL 스킴입니다(https·http·ssh·git만 허용): '\(raw)'."
        case .credentialsNotAllowed:
            return "저장소 URL에 자격증명(비밀번호)을 포함할 수 없습니다."
        case .missingHost(let raw):
            return "저장소 URL에 host가 없습니다: '\(raw)'."
        case .missingPath(let raw):
            return "저장소 URL에 경로(owner/repo)가 없습니다: '\(raw)'."
        }
    }
}
