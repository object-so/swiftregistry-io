import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// 소스 저장소 URL의 **정규형(canonical)**.
///
/// 정규화 규칙(정본 — Phase 1 epic):
/// - 지원 스킴: `https`·`http`·`ssh`·`git` 및 scp 유사 ssh(`git@host:owner/repo`). 그 외 스킴은 거부.
/// - scp 유사/`ssh://`/`git://`/`http`를 모두 `https` 정규형으로 수렴.
/// - `.git` 접미사 제거, 경로 unreserved 퍼센트 이스케이프 디코드(reserved는 유지), host·path 소문자화.
/// - 경로는 **owner/repo** 2개 이상 세그먼트를 요구. **비표준 포트는 보존**(기본 포트만 생략).
/// - IPv6 host는 대괄호로 유지.
///
/// **보안:** 정규형은 userinfo를 제거하므로 토큰이 섞인 입력(`https://token@host/...`)도 토큰이
/// 새지 않으며, 에러 메시지의 입력 문자열도 userinfo를 제거(redact)한다. password를 가진 URL은 거부한다.
///
/// 같은 정규형(`canonical`)을 가지면 **충돌**로 본다(서로 다른 표기를 한 저장소로 수렴, 유니크
/// 제약으로 중복 등록 거부).
public struct RepositoryURL: Hashable, Sendable, Codable, CustomStringConvertible {
    /// 충돌 판정·유니크 제약에 쓰는 정규형 `https://host[:port]/owner/repo[/...]`.
    public let canonical: String

    /// 임의 저장소 URL 표기를 검증·정규화한다.
    /// - Throws: 빈 문자열·파싱 불가·미지원 스킴·자격증명·포트 오류·host/경로 누락 시 ``RepositoryURLError``.
    public init(_ raw: String) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RepositoryURLError.empty }
        self.canonical = try Self.canonicalize(trimmed)
    }

    public var description: String { canonical }

    /// 정규형의 host(포트·경로 제외, 소문자, IPv6는 대괄호 없는 형태). 미러 공개-호스트 판정(#72)에 쓴다.
    /// 정규형은 항상 잘 형성된 `https://host[:port]/owner/repo`이므로 파싱 실패는 없다(방어적으로 옵셔널).
    public var host: String? {
        URLComponents(string: canonical)?.host?.lowercased()
    }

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

    private static let defaultPorts: [String: Int] = ["https": 443, "http": 80, "ssh": 22, "git": 9418]
    private static let supportedSchemes: Set<String> = ["https", "http", "ssh", "git"]

    static func canonicalize(_ input: String) throws -> String {
        // 에러 메시지에는 userinfo를 제거한 형태만 노출한다(토큰 누출 방지).
        let safe = redactUserInfo(input)
        let prepared = rewriteScpLike(input)

        guard let components = URLComponents(string: prepared),
              let scheme = components.scheme?.lowercased() else {
            throw RepositoryURLError.unparsable(safe)
        }
        guard Self.supportedSchemes.contains(scheme) else {
            throw RepositoryURLError.unsupportedScheme(safe)
        }
        // password를 가진 URL은 자격증명 누출 위험이 있어 거부한다(ssh의 `git@`처럼 user만 있는 건 허용).
        guard components.password == nil else {
            throw RepositoryURLError.credentialsNotAllowed
        }
        // query/fragment는 저장소 URL에 의미가 없다. 조용히 버려 정규형이 충돌하게 두지 않고 거부한다
        // (예: `.../repo?access_token=...`이 `.../repo`와 같은 정규형이 되는 것 방지).
        guard components.query == nil, components.fragment == nil else {
            throw RepositoryURLError.unexpectedComponent(safe)
        }
        // host는 percentEncodedHost로 받는다. URLComponents.host는 이미 디코드되어, `%2F` 같은
        // 인코딩된 구분자가 host에 섞이면 정규형에서 경로로 새어들어 다른 저장소를 가리킬 수 있다.
        guard let encodedHost = components.percentEncodedHost, !encodedHost.isEmpty,
              !encodedHost.contains("%") else {
            throw RepositoryURLError.invalidHost(safe)
        }
        let host = encodedHost.lowercased()
        guard Self.isValidHost(host) else {
            throw RepositoryURLError.invalidHost(safe)
        }

        // 포트는 authority에서 직접 추출·검증한다(범위 초과/비숫자 포트는 거부).
        let port = try resolvePort(prepared: prepared, safe: safe)

        // 경로는 **unreserved** 퍼센트 이스케이프만 디코드한다. 완전 디코드(`components.path`)는
        // reserved(`%3F`→`?` 등)를 풀어 정규형이 입력과 다른 경로를 가리키게 만든다.
        // 인코딩된 경로 구분자(%2F/%5C)는 거부한다. clone 클라이언트가 이를 슬래시로 디코드하면
        // 정규형이 검증한 경로와 다른 저장소로 순회될 수 있다(.. 검사도 우회).
        let encodedPath = components.percentEncodedPath.lowercased()
        guard !encodedPath.contains("%2f"), !encodedPath.contains("%5c") else {
            throw RepositoryURLError.missingPath(safe)
        }
        let decodedPath = decodeUnreservedPercentEscapes(components.percentEncodedPath).lowercased()
        // 빈 세그먼트(연속 슬래시·절대 scp 경로 `host:/...`)는 거부한다. 선두 "/"와 단일 말미 "/"만 정리.
        var segments = decodedPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if segments.first == "" { segments.removeFirst() }
        if segments.last == "" { segments.removeLast() }
        guard !segments.isEmpty, !segments.contains("") else {
            throw RepositoryURLError.missingPath(safe)
        }
        // `.git`은 **마지막 세그먼트의 이름 일부일 때만** 제거한다('repo.git'→'repo').
        if let last = segments.last, last != ".git", last.hasSuffix(".git") {
            segments[segments.count - 1] = String(last.dropLast(4))
        }
        // owner/repo(2세그먼트 이상) + 예약/순회 세그먼트 거부: `.`/`..`(경로 순회) 및 **어느 위치든**
        // 단독 `.git`(self-hosted Git에서 다른 clone 엔드포인트일 수 있는 예약 세그먼트).
        guard segments.count >= 2,
              !segments.contains(where: { $0 == "." || $0 == ".." || $0 == ".git" }) else {
            throw RepositoryURLError.missingPath(safe)
        }

        // IPv6 리터럴 host는 대괄호로 감싼다(콜론이 포트와 혼동되지 않게). URLComponents.host는
        // IPv6를 이미 대괄호로 반환하므로, 대괄호가 없을 때만 감싼다(이중 래핑 방지).
        let hostAuthority = host.hasPrefix("[") ? host : (host.contains(":") ? "[\(host)]" : host)
        var authority = hostAuthority
        if let port {
            // 포트 생략 조건: (1) 원본 스킴의 기본 포트, 또는 (2) http/https 입력의 443
            //  — 이 경우만 https 정규화 후 443이 중복이다. ssh/git의 443(SSH-over-443 등)은
            //  비표준 포트이므로 **보존**해 별개 엔드포인트가 충돌하지 않게 한다.
            let redundant = port == Self.defaultPorts[scheme]
                || (port == 443 && (scheme == "http" || scheme == "https"))
            if !redundant { authority += ":\(port)" }
        }

        return "https://\(authority)/\(segments.joined(separator: "/"))"
    }

    /// scp 유사 콜론(`[user@]host:owner/repo`)을 슬래시 경로로 바꿔 `URLComponents`가 파싱하게 한다.
    /// **scp 재작성은 스킴 없는 입력과 `ssh://`에만 적용**한다. http/https/git URL의 콜론은 포트이므로
    /// 건드리지 않는다(비숫자 포트는 후속 파싱에서 거부되게 둔다).
    private static func rewriteScpLike(_ raw: String) -> String {
        if let schemeRange = raw.range(of: "://") {
            let scheme = raw[..<schemeRange.lowerBound].lowercased()
            let afterScheme = String(raw[schemeRange.upperBound...])
            // ssh://는 scp 스타일 콜론 경로를 허용하되, 숫자 콜론은 실제 포트로 본다.
            if scheme == "ssh", let rewritten = rewriteAuthorityColon(afterScheme, treatNumericAsPort: true) {
                return "ssh://\(rewritten)"
            }
            return raw
        }
        // 스킴 없음: scp 유사. scp 콜론은 항상 경로 구분자다(숫자 owner도 포트가 아님).
        if let rewritten = rewriteAuthorityColon(raw, treatNumericAsPort: false) {
            return "ssh://\(rewritten)"
        }
        return "https://\(raw)"
    }

    /// authority의 scp 콜론(`host:path`)을 `host/path`로 바꾼다. 변경하지 않을 경우 `nil`.
    /// - `treatNumericAsPort`: true면 콜론 뒤 전부 숫자일 때 실제 포트로 보고 재작성하지 않는다(ssh).
    private static func rewriteAuthorityColon(_ value: String, treatNumericAsPort: Bool) -> String? {
        let slashIndex = value.firstIndex(of: "/")
        let authority = slashIndex.map { String(value[..<$0]) } ?? value
        let rest = slashIndex.map { String(value[$0...]) } ?? ""

        // userinfo와 host 분리. scp 콜론은 host에만 있으므로 user:password 콜론과 혼동하지 않게
        // 마지막 `@` 뒤에서만 콜론을 찾는다.
        let userinfo: Substring
        let hostPart: Substring
        if let atIndex = authority.lastIndex(of: "@") {
            userinfo = authority[...atIndex]
            hostPart = authority[authority.index(after: atIndex)...]
        } else {
            userinfo = ""
            hostPart = Substring(authority)
        }
        // IPv6 대괄호 host: 대괄호 **안** 콜론은 주소의 일부이므로 무시하고, 닫는 `]` **뒤**의 콜론만
        // scp 경로 콜론으로 처리한다(`git@[2001:db8::1]:org/repo`).
        let hostBeforeColon: Substring
        let afterColon: Substring
        if hostPart.hasPrefix("[") {
            guard let close = hostPart.firstIndex(of: "]") else { return nil }
            let afterBracket = hostPart[hostPart.index(after: close)...]
            guard afterBracket.hasPrefix(":") else { return nil }  // 포트(:num)나 콜론 없음은 그대로 둔다
            hostBeforeColon = hostPart[...close]                   // "[...]" 포함
            afterColon = afterBracket.dropFirst()
        } else {
            guard let colonIndex = hostPart.firstIndex(of: ":") else { return nil }
            hostBeforeColon = hostPart[..<colonIndex]
            afterColon = hostPart[hostPart.index(after: colonIndex)...]
        }

        if treatNumericAsPort {
            // ssh://: 콜론 뒤가 비었거나(빈 포트) 전부 숫자(실제 포트)면 재작성하지 않는다(후속 파싱에
            // 위임). 비숫자면 ssh 포트일 수 없으므로 scp 경로 콜론이 확실해, host 점/userinfo 없이도
            // 재작성한다(`ssh://gitlab:org/repo`).
            if afterColon.isEmpty || afterColon.allSatisfy({ $0.isASCII && $0.isNumber }) { return nil }
        } else {
            // 스킴 없는 입력: `file:/path`·`ftp:host/...` 같은 scheme:path 형태가 scp로 오인되지 않게
            // scp 근거(userinfo 또는 host의 점)를 요구한다.
            guard !userinfo.isEmpty || hostBeforeColon.contains(".") else { return nil }
        }
        return "\(userinfo)\(hostBeforeColon)/\(afterColon)\(rest)"
    }

    /// `prepared`의 authority에서 포트를 추출·검증한다. 포트가 없으면 `nil`,
    /// 비숫자/범위 초과(1–65535)면 ``RepositoryURLError/invalidPort(_:)``.
    private static func resolvePort(prepared: String, safe: String) throws -> Int? {
        guard let schemeRange = prepared.range(of: "://") else { return nil }
        let after = prepared[schemeRange.upperBound...]
        let authority = after.prefix { $0 != "/" }
        let hostPort: Substring = authority.lastIndex(of: "@").map {
            authority[authority.index(after: $0)...]
        } ?? authority

        let portString: Substring?
        if hostPort.hasPrefix("[") {
            guard let close = hostPort.firstIndex(of: "]") else { throw RepositoryURLError.unparsable(safe) }
            let afterClose = hostPort[hostPort.index(after: close)...]
            portString = afterClose.hasPrefix(":") ? afterClose.dropFirst() : nil
        } else if let colon = hostPort.firstIndex(of: ":") {
            portString = hostPort[hostPort.index(after: colon)...]
        } else {
            portString = nil
        }

        // 콜론(포트 구분자)이 없으면 포트 없음. 콜론이 있는데 비어 있으면(`host:/...`) 거부한다.
        guard let portString else { return nil }
        guard !portString.isEmpty, let port = Int(portString), (1...65535).contains(port) else {
            throw RepositoryURLError.invalidPort(safe)
        }
        return port
    }

    /// 경로의 **unreserved**(RFC 3986: ALPHA·DIGIT·`-`·`.`·`_`·`~`) 퍼센트 이스케이프만 디코드한다.
    /// reserved 이스케이프는 대문자 16진수로 정규화해 그대로 둔다(정규형이 입력 경로 정체성을 유지).
    private static func decodeUnreservedPercentEscapes(_ value: String) -> String {
        let chars = Array(value)
        var result = ""
        var index = 0
        while index < chars.count {
            if chars[index] == "%", index + 2 < chars.count,
               let high = chars[index + 1].hexDigitValue, let low = chars[index + 2].hexDigitValue {
                let byte = high * 16 + low
                let character = Character(UnicodeScalar(UInt8(byte)))
                if isUnreserved(character) {
                    result.append(character)
                } else {
                    result.append("%")
                    result.append(String(format: "%02X", byte))
                }
                index += 3
            } else {
                result.append(chars[index])
                index += 1
            }
        }
        return result
    }

    /// host가 유효한 형태인지(디코드된 구분자/제어문자 배제). IPv6는 대괄호 안에 hex·`:`·`.`만,
    /// 그 외에는 ASCII 알파뉴메릭·`-`·`.`만 허용한다.
    private static func isValidHost(_ host: String) -> Bool {
        if host.hasPrefix("[") {
            guard host.hasSuffix("]") else { return false }
            return isValidIPv6(host.dropFirst().dropLast())
        }
        guard !host.isEmpty, host.count <= 253 else { return false }
        let charsetOK = host.allSatisfy {
            ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "."
        }
        guard charsetOK else { return false }
        // DNS 라벨 검증: 빈 라벨(`.`·`a..b`·선두/말미 점) 금지, 선두·말미 하이픈 금지, 라벨 ≤63옥텟.
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.allSatisfy {
            !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-"
        }
    }

    /// 대괄호 안 문자열이 유효한 IPv6 리터럴인지 `inet_pton`으로 검증한다(`[::::]`·`[1.2.3]` 거부).
    private static func isValidIPv6(_ inner: Substring) -> Bool {
        guard !inner.isEmpty else { return false }
        var address = in6_addr()
        return inet_pton(AF_INET6, String(inner), &address) == 1
    }

    private static func isUnreserved(_ character: Character) -> Bool {
        guard character.isASCII else { return false }
        return character.isLetter || character.isNumber
            || character == "-" || character == "." || character == "_" || character == "~"
    }

    /// authority의 userinfo(`...@`)와 쿼리/프래그먼트를 제거한 표시용 문자열
    /// (에러 메시지에서 자격증명·토큰 누출 방지 — userinfo뿐 아니라 `?access_token=...`도 제거).
    private static func redactUserInfo(_ input: String) -> String {
        let withoutQuery = input.prefix { $0 != "?" && $0 != "#" }
        func stripAuthority(_ authority: Substring) -> Substring {
            authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
        }
        if let range = withoutQuery.range(of: "://") {
            let scheme = withoutQuery[..<range.lowerBound]
            let after = withoutQuery[range.upperBound...]
            let slash = after.firstIndex(of: "/")
            let authority = slash.map { after[..<$0] } ?? after
            let rest = slash.map { after[$0...] } ?? ""
            return "\(scheme)://\(stripAuthority(authority))\(rest)"
        }
        let slash = withoutQuery.firstIndex(of: "/")
        let authority = slash.map { withoutQuery[..<$0] } ?? withoutQuery
        let rest = slash.map { withoutQuery[$0...] } ?? ""
        return "\(stripAuthority(authority))\(rest)"
    }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(canonical)
    }
}

/// ``RepositoryURL`` 검증 실패 사유. 입력을 메시지에 포함하되 자격증명(userinfo)은 제거한다.
public enum RepositoryURLError: Error, Equatable, Sendable, CustomStringConvertible {
    case empty
    case unparsable(String)
    case unsupportedScheme(String)
    /// password를 가진 URL(자격증명 누출 위험).
    case credentialsNotAllowed
    /// query/fragment 등 저장소 URL에 부적절한 구성요소를 포함한다.
    case unexpectedComponent(String)
    case missingHost(String)
    /// host에 인코딩된 구분자·허용 외 문자가 있다(정규형 경로로 새어드는 것을 차단).
    case invalidHost(String)
    /// `owner/repo` 형태(2개 이상 세그먼트)가 아니거나 `.`/`..` 순회 세그먼트를 포함한다.
    case missingPath(String)
    /// 포트가 숫자가 아니거나 1–65535 범위를 벗어났다.
    case invalidPort(String)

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
        case .unexpectedComponent(let raw):
            return "저장소 URL에 query/fragment를 포함할 수 없습니다: '\(raw)'."
        case .missingHost(let raw):
            return "저장소 URL에 host가 없습니다: '\(raw)'."
        case .invalidHost(let raw):
            return "저장소 URL host가 유효하지 않습니다(인코딩된 구분자·허용 외 문자): '\(raw)'."
        case .missingPath(let raw):
            return "저장소 URL 경로가 owner/repo 형태가 아닙니다: '\(raw)'."
        case .invalidPort(let raw):
            return "저장소 URL 포트가 유효하지 않습니다(1–65535): '\(raw)'."
        }
    }
}
