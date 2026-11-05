import Vapor
import NIOCore

/// 절대 URL + RFC 8288 `Link` 헤더 구성 헬퍼. SE-0292 §4.1/§4.2의 `releases[v].url`과
/// latest/successor/predecessor Link는 모두 **절대** URL이며 라우트가 base를 소유한다.
/// base(`scope`/`name`/`version`)는 이미 정규화(소문자·precedence 정규형)되어 path segment와 일치한다.
enum RegistryURLBuilder {
    /// 끝 슬래시 1개를 제거한다(`https://r/` → `https://r`). base를 origin 정규형으로 만든다.
    static func trimmingTrailingSlash(_ base: String) -> String {
        base.hasSuffix("/") ? String(base.dropLast()) : base
    }

    static func packageURL(base: String, scope: String, name: String) -> String {
        "\(trimmingTrailingSlash(base))/\(scope)/\(name)"
    }

    /// `base + "/" + scope + "/" + name + "/" + version` 절대 릴리스 URL.
    /// scope/name은 canonical 소문자, version은 `precedenceDescription`(URL path segment와 일치).
    static func releaseURL(base: String, scope: String, name: String, version: String) -> String {
        "\(trimmingTrailingSlash(base))/\(scope)/\(name)/\(version)"
    }

    /// 무버전 기본 매니페스트(`.../{version}/Package.swift`) 절대 URL.
    static func manifestURL(base: String, scope: String, name: String, version: String) -> String {
        "\(releaseURL(base: base, scope: scope, name: name, version: version))/Package.swift"
    }

    /// 특정 swift-version 매니페스트(`.../Package.swift?swift-version=<token>`) 절대 URL.
    /// `token`은 파일명 토큰(`Package@swift-<token>.swift`의 `<token>`)이며 SemVer 정규형 문자
    /// (`[0-9.]`)뿐이라 query 인코딩이 불필요하다.
    static func manifestURL(base: String, scope: String, name: String, version: String, swiftVersion token: String) -> String {
        "\(manifestURL(base: base, scope: scope, name: name, version: version))?swift-version=\(token)"
    }

    /// 요청 파생 base에 쓰는 Host가 안전한지(RFC 3986 reg-name + 선택 `:port`). 따옴표·꺾쇠·CR/LF·공백
    /// 등이 Link 헤더 프레이밍이나 JSON URL에 주입되는 것을 막는다. 비어 있지 않은 `host[:digits]` 또는 검증된 `[IPv6][:port]`만 허용.
    static func isSafeHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253 else { return false }
        if host.hasPrefix("[") {
            guard let closing = host.firstIndex(of: "]") else { return false }
            let address = String(host[host.index(after: host.startIndex)..<closing])
            guard address.contains(":"), address.allSatisfy({ $0.isASCII && ($0.isHexDigit || $0 == ":" || $0 == ".") }),
                  (try? SocketAddress(ipAddress: address, port: 0)) != nil else { return false }
            let suffix = host[host.index(after: closing)...]
            if suffix.isEmpty { return true }
            guard suffix.first == ":", let port = Int(suffix.dropFirst()), (1...65535).contains(port),
                  suffix.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            return true
        }
        let parts = host.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return false }
        let name = parts[0]
        guard !name.isEmpty, name.allSatisfy({ ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "-")
        }) else { return false }
        if parts.count == 2 {
            let port = parts[1]
            guard !port.isEmpty, port.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        }
        return true
    }
}

/// RFC 8288 `Link` 헤더 멤버(`<url>; rel="<relation>"`)를 모아 단일 값으로 직렬화한다.
/// 멤버 순서는 결정적(추가 순서)이며, 대상이 없는 rel은 호출부가 추가하지 않는다.
struct LinkHeaderBuilder {
    private var members: [String] = []

    /// `<absolute>; rel="relation"` 멤버를 추가한다(중복 방지 없음 — 호출부가 rel별 1회 추가).
    mutating func add(url: String, rel: String) {
        members.append("<\(url)>; rel=\"\(rel)\"")
    }

    /// 서버 저장값을 그대로 출력할 뿐 metadata URL을 신뢰 판정에 사용하지 않는다.
    mutating func addRepositories(canonicalURL: String?, repositoryURLs: [String]) {
        let urls = repositoryURLs.filter(Self.isSafeRepositoryURL)
        let canonical = canonicalURL.flatMap { Self.isSafeRepositoryURL($0) ? $0 : nil }
            ?? (canonicalURL == nil ? urls.first { $0.lowercased().hasPrefix("https://") } : nil)
        if let canonical { add(url: canonical, rel: "canonical") }
        var seen = Set<String>()
        if let canonical { seen.insert(canonical) }
        var count = 0
        for url in urls where seen.insert(url).inserted {
            guard count < 8 else { break }
            add(url: url, rel: "alternate")
            count += 1
        }
    }

    private static func isSafeRepositoryURL(_ value: String) -> Bool {
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "<>,;\"\\"))
        guard value.rangeOfCharacter(from: forbidden) == nil,
              let separator = value.range(of: "://"),
              ["http", "https", "ssh", "git"].contains(value[..<separator.lowerBound].lowercased()),
              separator.upperBound < value.endIndex else { return false }
        // SE-0292의 ssh colon-form authority도 원문 그대로 허용한다.
        let authority = value[separator.upperBound...].prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        return !authority.isEmpty
    }

    /// 멤버가 하나도 없으면 nil(헤더 자체를 생략), 있으면 콤마로 결합한 단일 `Link` 값.
    var headerValue: String? {
        members.isEmpty ? nil : members.joined(separator: ", ")
    }
}
