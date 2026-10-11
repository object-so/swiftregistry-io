import FluentKit
import Foundation
import SQLKit

/// 조직의 JFrog Artifactory Swift 저장소 연결. `(organization, name)` 으로 유일.
/// #79 — 이후 모든 Phase 8 계층(설정 생성기·API·CLI·doctor)의 공통 입력.
public final class JFrogIntegration: Model, @unchecked Sendable {
    public static let schema = "jfrog_integrations"

    @ID(key: .id)
    public var id: UUID?

    @Parent(key: "organization_id")
    public var organization: Organization

    /// 조직 내 식별 이름.
    @Field(key: "name")
    public var name: String

    /// JFrog Swift 저장소 base URL(정규화됨 — 후행 슬래시 제거).
    @Field(key: "base_url")
    public var baseURL: String

    /// Artifactory 저장소 키(예: `swift-virtual`).
    @Field(key: "repository_key")
    public var repositoryKey: String

    /// 저장소 레이아웃 종류.
    @Field(key: "store_type")
    public var storeType: JFrogStoreType

    /// 인증 참조 종류(`environmentVariable`/`keychainReference`/`serverSecretID`) — 값 자체가 아니라
    /// "어디서 찾을지"만 저장한다. 실제 토큰은 이 테이블에도, 다른 어떤 컬럼에도 평문 저장되지 않는다.
    @Field(key: "auth_reference_kind")
    public var authReferenceKind: String

    /// 인증 참조 식별자(환경변수 이름/keychain 키/서버 시크릿 ID) — 토큰 값 자체가 아니다.
    @Field(key: "auth_reference_value")
    public var authReferenceValue: String

    @Timestamp(key: "created_at", on: .create)
    public var createdAt: Date?

    @Timestamp(key: "updated_at", on: .update)
    public var updatedAt: Date?

    public init() {}

    /// JFrog 연결을 생성한다. base URL은 **HTTPS만**, **사설/루프백/링크로컬 IP 리터럴과 localhost류
    /// 호스트명은 거부**한다(SSRF 방어 — 클라우드 메타데이터 엔드포인트 169.254.169.254 포함). 포트가
    /// 있으면 1~65535 십진수여야 하고, repo key는 Artifactory 저장소 키 형식만 허용한다. 인증 참조
    /// 식별자는 비어 있을 수 없다.
    /// - Throws: 검증 실패 시 ``JFrogIntegrationError``.
    public init(
        id: UUID? = nil,
        organizationID: Organization.IDValue,
        name: String,
        baseURL: String,
        repositoryKey: String,
        storeType: JFrogStoreType,
        authReference: JFrogAuthReference
    ) throws {
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = repositoryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let (kind, authValue) = Self.encode(authReference)
        let trimmedAuthValue = authValue.trimmingCharacters(in: .whitespacesAndNewlines)
        try Self.validateBaseURL(trimmedURL)
        try Self.validateRepositoryKey(trimmedKey)
        try Self.validateAuthReferenceValue(trimmedAuthValue)
        self.id = id
        self.$organization.id = organizationID
        self.name = name
        self.baseURL = Self.normalizeBaseURL(trimmedURL)
        self.repositoryKey = trimmedKey
        self.storeType = storeType
        self.authReferenceKind = kind
        self.authReferenceValue = trimmedAuthValue
    }

    /// 디코딩된 인증 참조. 저장된 kind가 알 수 없으면 nil(마이그레이션 불일치 등 방어적 처리).
    public var authReference: JFrogAuthReference? {
        Self.decode(kind: authReferenceKind, value: authReferenceValue)
    }

    // MARK: - Base URL 검증(SSRF 방어) — init + 미들웨어에서 공유.

    /// base URL 정책 검증. 모든 저장 경로에서 공유한다(init + 미들웨어). 선행/후행 공백이 스킴 검사를
    /// 우회하지 못하도록 **내부에서 trim** 후 검사한다.
    public static func validateBaseURL(_ url: String) throws {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw JFrogIntegrationError.emptyBaseURL }
        guard !trimmed.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else {
            throw JFrogIntegrationError.invalidBaseURLForm
        }
        guard trimmed.contains("://") else { throw JFrogIntegrationError.invalidBaseURLForm }
        let schemeRange = trimmed.range(of: "://")!
        let scheme = trimmed[..<schemeRange.lowerBound].lowercased()
        guard scheme == "https" else { throw JFrogIntegrationError.httpsRequired }

        let afterScheme = trimmed[schemeRange.upperBound...]
        let authority = afterScheme.prefix { $0 != "/" }
        guard !authority.isEmpty, !authority.contains(where: \.isWhitespace) else {
            throw JFrogIntegrationError.invalidBaseURLForm
        }
        // authority는 ASCII만 허용한다. 비-ASCII를 두면 이 검증기와 실제 해석기(Foundation
        // `URL(string:)`)가 서로 다른 문자열을 보게 된다 — 전각 숫자 `１２７.０.０.１`이나 표의문자
        // 마침표 `127。0。0。1`은 여기서는 호스트명으로 통과하지만 IDNA 정규화를 거치면 `127.0.0.1`이
        // 되어 루프백에 도달한다. 국제화 도메인은 punycode(`xn--…`, ASCII)로 제공해야 한다.
        // 경로(path)의 비-ASCII는 SSRF 판정과 무관하므로 제한하지 않는다.
        guard authority.allSatisfy(\.isASCII) else { throw JFrogIntegrationError.invalidBaseURLForm }
        // userinfo(자격증명)는 self-hosted MirrorProfile과 동일하게 전면 거부 — 토큰이 URL에 섞이는
        // 경로 자체를 없앤다.
        guard !authority.contains("@") else { throw JFrogIntegrationError.credentialsNotAllowed }
        guard !trimmed.contains("?"), !trimmed.contains("#") else {
            throw JFrogIntegrationError.unexpectedComponent
        }

        let hostPort = authority
        let host = Self.extractHost(from: hostPort)
        guard !host.isEmpty else { throw JFrogIntegrationError.invalidBaseURLForm }
        try Self.validatePort(in: hostPort)
        if hostPort.hasPrefix("[") {
            // RFC 3986상 대괄호 authority는 IPv6 리터럴뿐이다. zone-id를 제거해도 IPv6로 파싱되지
            // 않으면 호스트명으로 통과시키지 않는다 — 통과시키면 `[fe80::1%25eth0]`처럼 파서만
            // 실패시켜 `fe80::/10` 차단을 우회할 수 있다.
            guard Self.parseIPv6(Self.strippingZoneID(host).lowercased()) != nil else {
                throw JFrogIntegrationError.invalidBaseURLForm
            }
        } else if host.contains("%") {
            // 비-리터럴 호스트의 퍼센트 인코딩은 IP 리터럴을 감추는 난독화 벡터다(`%31%32%37...` → 127.x).
            throw JFrogIntegrationError.invalidBaseURLForm
        }
        let policyHost = Self.normalizeHostForPolicy(host)
        guard !Self.isNumericHostSpelling(policyHost) || Self.parseIPv4(policyHost) != nil else {
            throw JFrogIntegrationError.invalidBaseURLForm
        }
        // 위 검사들이 못 잡는 문법은 **다운스트림 소비자가 실제로 쓰는 파서**에 위임한다. 손으로 쓴
        // authority 스캐너는 `https://acme.jfrog.io\artifactory`처럼 `/`가 아닌 구분자를 호스트에
        // 흡수해 통과시키지만 Foundation은 nil을 돌려준다 — 그 간극을 두면 저장은 되는데 설정
        // 생성·연결 테스트에서 쓸 수 없는 값이 영속된다(`RegistriesConfiguration`이 같은 파서 사용).
        // 호스트 문자열까지 대조하지는 않는다 — Foundation은 zone-id의 `%25`를 디코딩하는 반면 이
        // 파서는 원문을 유지해 표기 차이만으로 어긋나며, 그 표기 차이는 위의 zone-id·퍼센트·비-ASCII
        // 가드가 이미 개별적으로 처리한다.
        guard let parsed = URL(string: trimmed), parsed.host != nil else {
            throw JFrogIntegrationError.invalidBaseURLForm
        }
        guard Self.isPublicHost(host) else { throw JFrogIntegrationError.privateOrLoopbackHost }
    }

    /// authority(`host[:port]` 또는 `[ipv6]:port`)에서 host만 추출한다(포트 제거, IPv6 대괄호 제거).
    static func extractHost(from authority: Substring) -> String {
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return "" }
            return String(authority[authority.index(after: authority.startIndex)..<close])
        }
        if let colon = authority.firstIndex(of: ":") {
            return String(authority[..<colon])
        }
        return String(authority)
    }

    /// authority의 포트를 검증한다. 콜론이 없으면 통과, 있으면 **1~65535 십진수**여야 한다. 검증 없이
    /// 무시하면 `acme.jfrog.io:abc`·`:99999` 같은 사용 불가 엔드포인트가 그대로 저장돼, 도메인 모델이
    /// 검증했다고 약속한 값에 대해 이후 설정 생성·연결 테스트 경로가 실패한다.
    static func validatePort(in authority: Substring) throws {
        let portPart: Substring
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { throw JFrogIntegrationError.invalidBaseURLForm }
            let afterBracket = authority[authority.index(after: close)...]
            if afterBracket.isEmpty { return }
            guard afterBracket.hasPrefix(":") else { throw JFrogIntegrationError.invalidBaseURLForm }
            portPart = afterBracket.dropFirst()
        } else {
            guard let colon = authority.firstIndex(of: ":") else { return }
            portPart = authority[authority.index(after: colon)...]
        }
        // 선행 0을 거부한다 — 허용하면 길이 제한(<=5) 탓에 `:00443`은 통과하고 `:065535`는
        // 거부되는 비일관이 생긴다. 정규 표기 하나만 받는 편이 일관적이다.
        guard !portPart.isEmpty, portPart.count <= 5, portPart.first != "0",
            portPart.allSatisfy({ $0.isASCII && $0.isNumber }),
            let port = Int(portPart), (1...65535).contains(port)
        else { throw JFrogIntegrationError.invalidPort }
    }

    /// IPv6 zone identifier(`fe80::1%eth0`, URL에서는 `%`가 `%25`로 인코딩됨)를 제거한다. zone-id는
    /// 스코프 주소(링크로컬 등) 전용이므로 제거 후 판정해야 `fe80::/10` 차단이 우회되지 않는다.
    static func strippingZoneID(_ host: String) -> String {
        guard let percent = host.firstIndex(of: "%") else { return host }
        return String(host[..<percent])
    }

    /// host가 사설/루프백/링크로컬/예약 IP 리터럴이거나 `localhost`류가 아니면 true.
    /// DNS 이름(예: `mycompany.jfrog.io`)은 리터럴이 아니므로 통과시킨다 — 실제 해석 시점(#81 test
    /// connection의 아웃바운드 호출)의 DNS 리바인딩 방어는 이 정적 검증의 범위 밖이며 별도 과제다.
    /// 정책 판정용 정규화: 소문자 + 후행 루트 점 제거. 후행 루트 점(`localhost.`)은 루트까지 명시한
    /// 정규 FQDN 표기이고 동일하게 해석되므로, 제거하지 않으면 문자열 비교와 IP 파싱이 전부 빗나간다.
    static func normalizeHostForPolicy(_ host: String) -> String {
        var lower = host.lowercased()
        while lower.hasSuffix(".") { lower.removeLast() }
        return lower
    }

    /// 호스트가 "숫자 표기"인지 — 정수(`2130706433`)·8진(`0177.0.0.1`)·16진(`0x7f000001`)·
    /// **혼합 16진**(`0x7f.0.0.1`, `127.0x0.0.1`)·축약(`127.1`)·선행 0(`127.0.0.01`) 전부 포함.
    /// 이 표기들은 ``parseIPv4``가 IP로 인식하지 못해 DNS 이름으로 통과하지만 리졸버는 전부
    /// `127.0.0.1`로 정규화한다 — 검증기와 해석기가 다른 것을 보는 상태이므로, 정규 점십진으로
    /// 파싱되지 않으면 거부한다.
    ///
    /// 판정은 **라벨 단위**로 한다(호스트 전체를 한 덩어리로 보면 `0x7f.0.0.1`처럼 16진 라벨과
    /// 십진 라벨이 섞인 표기를 놓친다). 모든 라벨이 십진수이거나 `0x`+16진수면 IP를 의도한 표기로 본다.
    ///
    /// **과잉 거부 위험이 없는 근거**: 리졸버는 이런 문자열을 DNS 조회 *이전에* `inet_aton`으로
    /// 선점한다(실측: `12345` → `0.0.48.57`, `2130706433` → `127.0.0.1`). 즉 전부 숫자인 호스트는
    /// 애초에 이름으로 도달할 경로가 없어 거부해도 잃을 정상 입력이 없다. `163.com`처럼 전부 숫자인
    /// SLD는 알파벳 TLD 라벨 덕분에 이 검사에 걸리지 않는다. (RFC 1123 §2.1도 최상위 라벨이
    /// 알파벳이라고 서술하나, 그 문장은 비규범 DISCUSSION이고 단일 라벨 호스트를 커버하지 못해
    /// 단독 근거로 쓰지 않는다.)
    static func isNumericHostSpelling(_ host: String) -> Bool {
        guard !host.isEmpty else { return false }
        for label in host.split(separator: ".", omittingEmptySubsequences: false) {
            guard !label.isEmpty else { return false }
            if label.hasPrefix("0x") || label.hasPrefix("0X") {
                let rest = label.dropFirst(2)
                guard !rest.isEmpty, rest.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return false }
            } else {
                guard label.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            }
        }
        return true
    }

    public static func isPublicHost(_ host: String) -> Bool {
        let lower = normalizeHostForPolicy(host)
        if lower == "localhost" || lower.hasSuffix(".localhost") || lower.hasSuffix(".local") {
            return false
        }
        if let v4 = parseIPv4(lower) {
            return !isPrivateOrReservedIPv4(v4)
        }
        if let v6 = parseIPv6(strippingZoneID(lower)) {
            // IPv4를 내장·별칭하는 범위는 임베디드 주소부터 판정한다 — 공인 IPv6처럼 보이지만
            // 실제로는 사설 IPv4를 가리킬 수 있다.
            if let embedded = embeddedIPv4(v6), isPrivateOrReservedIPv4(embedded) { return false }
            // 공인 IPv4 를 담았다고 전부 공개인 것은 아니다. 실제로 그 IPv4 로 연결되는 표기는 두 가지뿐이다:
            // IPv4-mapped(`::ffff:a.b.c.d`)와 well-known NAT64(`64:ff9b::a.b.c.d`). 그 밖에 마지막 32비트가 우연히
            // 공인 IPv4 처럼 읽히는 주소(`::dead:beef:8.8.8.8`, 폐지된 `::a.b.c.d` 등)는 예약 공간의 IPv6 일 뿐이므로
            // 아래 허용 목록(글로벌 유니캐스트)이 판정한다. 6to4(`2002::/16`)는 글로벌 유니캐스트 안에 있다.
            if isIPv4MappedOrWellKnownNAT64(v6) { return true }
            return !isPrivateOrReservedIPv6(v6)
        }
        return true
    }

    /// 표준 점십진(dotted-decimal) IPv4만 인식한다(선행 0 있는 옥텟은 8진수 오인 방지를 위해 거부 —
    /// 예: "127.0.0.01"). 이 함수가 인식하지 못하는 비표준 숫자 표기(정수/8진/16진/축약)는
    /// ``isNumericHostSpelling``이 걸러 ``validateBaseURL``에서 거부하므로 호스트명으로 새지 않는다.
    /// 남는 한계는 **DNS 이름이 사설 IP로 해석되는 경우**뿐이며, 그 방어는 실제 해석 시점(#81)의 몫이다.
    static func parseIPv4(_ host: String) -> [UInt8]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [UInt8] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber) else { return nil }
            if part.count > 1 && part.first == "0" { return nil }  // 선행 0(8진수 오인 방지)
            guard let value = UInt8(part) else { return nil }
            octets.append(value)
        }
        return octets
    }

    static func isPrivateOrReservedIPv4(_ octets: [UInt8]) -> Bool {
        let (a, b) = (octets[0], octets[1])
        if a == 0 { return true }  // 0.0.0.0/8
        if a == 10 { return true }  // 10.0.0.0/8
        if a == 127 { return true }  // 127.0.0.0/8 loopback
        if a == 169, b == 254 { return true }  // 169.254.0.0/16 link-local(클라우드 메타데이터 포함)
        if a == 172, (16...31).contains(b) { return true }  // 172.16.0.0/12
        if a == 192, b == 168 { return true }  // 192.168.0.0/16
        // 192.0.0.0/24 IETF 프로토콜 할당, 192.0.2.0/24 문서용(TEST-NET-1). `192.0.0.0/16` 전체가 아니다 —
        // 그 안의 다른 /24 는 일반 공인 주소다.
        if a == 192, b == 0, octets[2] == 0 || octets[2] == 2 { return true }
        if a == 192, b == 88, octets[2] == 99 { return true }  // 192.88.99.0/24 6to4 릴레이 애니캐스트(폐지)
        if a == 198, b == 51, octets[2] == 100 { return true }  // 198.51.100.0/24 문서용(TEST-NET-2)
        if a == 203, b == 0, octets[2] == 113 { return true }  // 203.0.113.0/24 문서용(TEST-NET-3)
        if a == 100, (64...127).contains(b) { return true }  // 100.64.0.0/10 CGNAT
        if a == 198, (18...19).contains(b) { return true }  // 198.18.0.0/15 벤치마크
        if a >= 224 { return true }  // 224.0.0.0/4 멀티캐스트 + 240.0.0.0/4 예약 + 255.255.255.255
        return false
    }

    /// 표준 콜론 표기(압축 `::` 포함) IPv6만 인식한다. 8개 16비트 그룹으로 반환.
    static func parseIPv6(_ host: String) -> [UInt16]? {
        guard host.contains(":") else { return nil }
        let doubleColonParts = host.components(separatedBy: "::")
        guard doubleColonParts.count <= 2 else { return nil }

        // `allowEmbeddedIPv4`: 임베디드 IPv4(dotted)는 주소의 **마지막 32비트**에만 올 수 있다
        // (RFC 4291 §2.2 form 3). 그러므로 `::` 앞 세그먼트에서는 아예 허용하지 않고, 뒤 세그먼트
        // (또는 `::`가 없는 전체)에서는 마지막 컴포넌트일 때만 허용한다. 이 제약이 없으면
        // `[127.0.0.1:1:2:3:4:5:6]`처럼 점 표기가 2그룹으로 확장돼 총 8그룹을 채우며 통과한다.
        func parseGroups(_ s: String, allowEmbeddedIPv4: Bool) -> [UInt16]? {
            if s.isEmpty { return [] }
            var groups: [UInt16] = []
            let parts = s.split(separator: ":", omittingEmptySubsequences: false)
            for (index, part) in parts.enumerated() {
                if part.contains(".") {
                    guard allowEmbeddedIPv4, index == parts.count - 1 else { return nil }
                    guard let v4 = parseIPv4(String(part)) else { return nil }
                    groups.append(UInt16(v4[0]) << 8 | UInt16(v4[1]))
                    groups.append(UInt16(v4[2]) << 8 | UInt16(v4[3]))
                    continue
                }
                guard !part.isEmpty, part.count <= 4, part.allSatisfy(\.isHexDigit) else { return nil }
                guard let value = UInt16(part, radix: 16) else { return nil }
                groups.append(value)
            }
            return groups
        }

        if doubleColonParts.count == 2 {
            guard let head = parseGroups(doubleColonParts[0], allowEmbeddedIPv4: false),
                let tail = parseGroups(doubleColonParts[1], allowEmbeddedIPv4: true)
            else {
                return nil
            }
            // `::`는 **최소 한 개** 이상의 0 그룹을 대체해야 한다(RFC 4291 §2.2). 8개 그룹이 이미
            // 다 있는데 `::`가 붙은 `1:2:3:4:5:6:7:8::`류는 잘못된 표기이므로 거부한다.
            let missing = 8 - head.count - tail.count
            guard missing > 0 else { return nil }
            return head + Array(repeating: 0, count: missing) + tail
        }
        guard let groups = parseGroups(host, allowEmbeddedIPv4: true), groups.count == 8 else { return nil }
        return groups
    }

    /// IPv4를 **내장하거나 별칭하는** IPv6 범위에서 임베디드 IPv4를 꺼낸다. 이 범위들은 IPv6
    /// 사설 대역 검사만으로는 걸러지지 않는다 — 예컨대 `2002:7f00:0001::`은 `fc00::/7`에도
    /// `fe80::/10`에도 걸리지 않지만 6to4로 감싼 `127.0.0.1`이다.
    static func embeddedIPv4(_ groups: [UInt16]) -> [UInt8]? {
        guard groups.count == 8 else { return nil }
        func bytes(_ high: UInt16, _ low: UInt16) -> [UInt8] {
            [UInt8(high >> 8), UInt8(high & 0xFF), UInt8(low >> 8), UInt8(low & 0xFF)]
        }
        // `::/64` 접두 — 마지막 32비트가 IPv4인 모든 형태를 한 규칙으로 덮는다. 개별 접두를
        // 열거하면 변형 하나씩 새기 때문이다(실제로 mapped만 잡던 시절 아래 셋이 전부 통과했다).
        //   `::a.b.c.d`           IPv4-compatible(RFC 4291 §2.5.5.1, 폐지)
        //   `::ffff:a.b.c.d`      IPv4-mapped(RFC 4291 §2.5.5.2)
        //   `::ffff:0:a.b.c.d`    IPv4-translated / SIIT
        // `::/64`는 예약 대역이라 글로벌 유니캐스트가 존재하지 않으므로 과잉 거부 위험이 없다.
        if groups[0...3].allSatisfy({ $0 == 0 }) { return bytes(groups[6], groups[7]) }
        // `2002:AABB:CCDD::/16` — 6to4(RFC 3056), 그룹 1·2가 IPv4
        if groups[0] == 0x2002 { return bytes(groups[1], groups[2]) }
        // `64:ff9b::a.b.c.d` — NAT64 well-known prefix(RFC 6052 §2.1), 그룹 6·7이 IPv4
        if groups[0] == 0x0064, groups[1] == 0xFF9B, groups[2...5].allSatisfy({ $0 == 0 }) {
            return bytes(groups[6], groups[7])
        }
        return nil
    }

    /// `::ffff:a.b.c.d`(IPv4-mapped) 또는 `64:ff9b::a.b.c.d`(well-known NAT64, /96)인가.
    static func isIPv4MappedOrWellKnownNAT64(_ groups: [UInt16]) -> Bool {
        guard groups.count == 8 else { return false }
        if groups[0...4].allSatisfy({ $0 == 0 }), groups[5] == 0xFFFF { return true }
        return groups[0] == 0x0064 && groups[1] == 0xFF9B && groups[2...5].allSatisfy { $0 == 0 }
    }

    static func isPrivateOrReservedIPv6(_ groups: [UInt16]) -> Bool {
        // 🔴 **허용 목록이다.** 전 세계에서 라우팅되는 IPv6 는 글로벌 유니캐스트 `2000::/3` 뿐이고, 나머지 공간
        // (`4000::/3`·`5f00::/8` 등)은 IANA 예약이다. 예약 대역을 하나씩 열거해 막으면 빠진 대역이 «공개»로 통과하고,
        // 그런 주소를 사내에서 라우팅하는 망에서는 SSRF 경로가 된다. 아래 개별 규칙은 `2000::/3` **안의** 특수 용도와,
        // 읽는 사람을 위한 설명이다(밖의 대역은 이 한 줄이 이미 막는다).
        if (groups[0] & 0xE000) != 0x2000 { return true }
        if groups.allSatisfy({ $0 == 0 }) { return true }  // :: (미지정)
        if groups[0...6].allSatisfy({ $0 == 0 }) && groups[7] == 1 { return true }  // ::1 loopback
        if (groups[0] & 0xFE00) == 0xFC00 { return true }  // fc00::/7 unique local
        if (groups[0] & 0xFFC0) == 0xFE80 { return true }  // fe80::/10 link-local
        if (groups[0] & 0xFFC0) == 0xFEC0 { return true }  // fec0::/10 site-local(폐지됐으나 여전히 라우팅되는 망 존재, RFC 3879)
        // `64:ff9b:1::/48` — local-use NAT64 접두(RFC 8215). RFC 6052의 임베딩 레이아웃이 접두
        // 길이(/48·/56·/64·/96)마다 달라 정적 추출로 전부 덮기 어렵고, 공개 레지스트리 엔드포인트가
        // local-use 접두로 주소지정될 일이 없으므로 **블록째** 거부한다. well-known `64:ff9b::/96`은
        // 임베디드 IPv4를 꺼내 판정하므로(공인 IPv4의 NAT64 경유는 정당) 여기서 다루지 않는다.
        // ⚠️ 사업자 고유 NSP(network-specific prefix)는 알 수 없어 정적 검증 범위 밖이다 — #81의 몫.
        if groups[0] == 0x0064, groups[1] == 0xFF9B, groups[2] == 0x0001 { return true }
        if (groups[0] & 0xFF00) == 0xFF00 { return true }  // ff00::/8 멀티캐스트
        if groups[0] == 0x2001, groups[1] == 0x0DB8 { return true }  // 2001:db8::/32 문서용
        if groups[0] == 0x3FFF, (groups[1] & 0xF000) == 0 { return true }  // 3fff::/20 문서용(RFC 9637)
        // 2001::/23 IETF 프로토콜 할당(TEREDO·벤치마크·ORCHID 등). 공개 레지스트리 엔드포인트가 쓸 주소가 아니다.
        if groups[0] == 0x2001, (groups[1] & 0xFE00) == 0 { return true }
        if groups[0] == 0x0100, groups[1...3].allSatisfy({ $0 == 0 }) { return true }  // 100::/64 폐기 전용
        return false
    }

    // MARK: - Repository key 검증

    /// Artifactory 저장소 키 형식(영숫자로 시작, 이후 영숫자/`-`/`_`/`.`, 1~64자).
    static func validateRepositoryKey(_ key: String) throws {
        guard !key.isEmpty else { throw JFrogIntegrationError.emptyRepositoryKey }
        guard key.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$"#, options: .regularExpression) != nil else {
            throw JFrogIntegrationError.invalidRepositoryKeyForm
        }
    }

    // MARK: - 인증 참조 검증

    /// 인증 참조 식별자 검증. 값 자체(토큰)가 아니라 "어디서 찾을지"만 담으므로 형식은 강제하지 않되,
    /// 비어 있으면 자격증명을 해석할 수 없는 행이 영속돼 이후 CLI/API/연결 테스트 경로가 전부 실패한다.
    static func validateAuthReferenceValue(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw JFrogIntegrationError.emptyAuthReference
        }
    }

    // MARK: - 정규화

    /// 후행 슬래시를 제거해 정규형으로 저장한다(비교·생성기 입력 안정화).
    static func normalizeBaseURL(_ url: String) -> String {
        var result = url
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }

    // MARK: - 인증 참조 인코딩(두 개의 평문 컬럼 — 종류 + 식별자, 토큰 값 아님)

    static func encode(_ reference: JFrogAuthReference) -> (kind: String, value: String) {
        switch reference {
        case .environmentVariable(let name): return ("environmentVariable", name)
        case .keychainReference(let name): return ("keychainReference", name)
        case .serverSecretID(let id): return ("serverSecretID", id)
        }
    }

    static func decode(kind: String, value: String) -> JFrogAuthReference? {
        switch kind {
        case "environmentVariable": return .environmentVariable(value)
        case "keychainReference": return .keychainReference(value)
        case "serverSecretID": return .serverSecretID(value)
        default: return nil
        }
    }
}

/// `jfrog_integrations` 테이블 생성. (organization, name) 복합 유일.
public struct CreateJFrogIntegration: AsyncMigration {
    public init() {}

    public func prepare(on database: any Database) async throws {
        try await database.schema(JFrogIntegration.schema)
            .id()
            .field("organization_id", .uuid, .required, .references(Organization.schema, "id", onDelete: .cascade))
            .field("name", .string, .required)
            .field("base_url", .string, .required)
            .field("repository_key", .string, .required)
            .field("store_type", .string, .required)
            .field("auth_reference_kind", .string, .required)
            .field("auth_reference_value", .string, .required)
            .field("created_at", .datetime)
            .field("updated_at", .datetime)
            .unique(on: "organization_id", "name")
            .create()

        // raw SQL 경로 백스톱: HTTPS 강제·자격증명 금지·알려진 store_type/auth kind만 허용.
        // 사설/링크로컬 IP 거부는 SQL 정규식으로 완전히 재현하기 어려워 앱 계층(init/미들웨어)에
        // 일임한다 — 여기서는 이미 처리된 명백한 위반(스킴·자격증명·공백)만 백스톱한다.
        if let sql = database as? any SQLDatabase {
            try await sql.raw("""
                ALTER TABLE jfrog_integrations
                ADD CONSTRAINT jfrog_base_url_https_no_secrets
                CHECK (
                    length(base_url) > 0
                    AND base_url = btrim(base_url, E' \\t\\n\\r\\f\\x0B')
                    AND base_url !~ '[[:space:]]'
                    AND base_url NOT LIKE '%?%'
                    AND base_url NOT LIKE '%#%'
                    AND base_url ~* '^https://'
                    AND base_url !~ '://[^/]*@'
                )
                """).run()
            try await sql.raw("""
                ALTER TABLE jfrog_integrations
                ADD CONSTRAINT jfrog_store_type_known
                CHECK (store_type IN ('virtual', 'remote', 'local'))
                """).run()
            try await sql.raw("""
                ALTER TABLE jfrog_integrations
                ADD CONSTRAINT jfrog_auth_reference_kind_known
                CHECK (auth_reference_kind IN ('environmentVariable', 'keychainReference', 'serverSecretID'))
                """).run()
            // 인증 참조 식별자가 비면 자격증명을 해석할 수 없는 행이 된다 — raw SQL 경로 백스톱.
            // 공백 문자 집합은 `base_url` 제약과 동일하게 **명시**한다 — 인자 하나짜리 `btrim`은
            // 스페이스만 제거하므로 `E'\t\n'` 같은 값이 앱 검증(거부)과 달리 통과해 버린다.
            try await sql.raw("""
                ALTER TABLE jfrog_integrations
                ADD CONSTRAINT jfrog_auth_reference_value_present
                CHECK (
                    length(auth_reference_value) > 0
                    AND auth_reference_value = btrim(auth_reference_value, E' \\t\\n\\r\\f\\x0B')
                )
                """).run()
        }
    }

    public func revert(on database: any Database) async throws {
        try await database.schema(JFrogIntegration.schema).delete()
    }
}

/// 모든 Fluent 저장 경로(빈 init + `.save()`, seed/import 포함)에서 base URL·repo key 정책을
/// 강제하는 미들웨어. throwing 편의 init을 우회하더라도 SSRF 벡터가 저장되지 않게 한다.
public struct JFrogIntegrationMiddleware: AsyncModelMiddleware {
    public init() {}

    public func create(model: JFrogIntegration, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        try Self.revalidate(model)
        try await next.create(model, on: db)
    }

    public func update(model: JFrogIntegration, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        try Self.revalidate(model)
        try await next.update(model, on: db)
    }

    private static func revalidate(_ model: JFrogIntegration) throws {
        model.baseURL = model.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        model.repositoryKey = model.repositoryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        model.authReferenceValue = model.authReferenceValue.trimmingCharacters(in: .whitespacesAndNewlines)
        try JFrogIntegration.validateBaseURL(model.baseURL)
        try JFrogIntegration.validateRepositoryKey(model.repositoryKey)
        try JFrogIntegration.validateAuthReferenceValue(model.authReferenceValue)
        model.baseURL = JFrogIntegration.normalizeBaseURL(model.baseURL)
    }
}

/// ``JFrogIntegration`` 구성 실패 사유.
public enum JFrogIntegrationError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyBaseURL
    case invalidBaseURLForm
    case httpsRequired
    case credentialsNotAllowed
    case unexpectedComponent
    case privateOrLoopbackHost
    case invalidPort
    case emptyRepositoryKey
    case invalidRepositoryKeyForm
    case emptyAuthReference

    public var description: String {
        switch self {
        case .emptyBaseURL:
            return "JFrog 저장소 base URL이 비어 있습니다."
        case .invalidBaseURLForm:
            return "JFrog 저장소 base URL 형식이 유효하지 않습니다."
        case .httpsRequired:
            return "JFrog 저장소 base URL은 HTTPS만 허용합니다."
        case .credentialsNotAllowed:
            return "JFrog 저장소 base URL에 자격증명(userinfo)을 포함할 수 없습니다. 인증은 별도 참조로 저장하세요."
        case .unexpectedComponent:
            return "JFrog 저장소 base URL에 query/fragment를 포함할 수 없습니다(토큰 누출 방지)."
        case .privateOrLoopbackHost:
            return "JFrog 저장소 base URL은 사설/루프백/링크로컬 호스트를 가리킬 수 없습니다(SSRF 방어)."
        case .invalidPort:
            return "JFrog 저장소 base URL의 포트가 유효하지 않습니다(1~65535 십진수만 허용)."
        case .emptyRepositoryKey:
            return "JFrog 저장소 키가 비어 있습니다."
        case .invalidRepositoryKeyForm:
            return "JFrog 저장소 키 형식이 유효하지 않습니다(영숫자로 시작, 영숫자/-/_/. 만 허용, 최대 64자)."
        case .emptyAuthReference:
            return "JFrog 인증 참조 식별자가 비어 있습니다(환경변수 이름/keychain 키/시크릿 ID 필요)."
        }
    }
}
