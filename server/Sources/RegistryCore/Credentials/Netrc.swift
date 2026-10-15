import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// netrc의 한 `machine` 항목(login/password). SwiftPM 레지스트리 인증(netrc)과 호환된다. `default`(이름 없는
/// fallback) 블록도 이 타입으로 표현하며(`isDefault == true`, `machine`은 빈 문자열) 라운드트립에서 보존한다.
public struct NetrcMachine: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "NetrcMachine([REDACTED])" }
    public var debugDescription: String { description }
    public let machine: String
    public let login: String
    public let password: String
    /// netrc `default` 블록(머신 이름 없는 fallback)이면 true — serialize가 `machine <name>` 대신 `default`로 쓴다.
    public let isDefault: Bool

    public init(machine: String, login: String, password: String, isDefault: Bool = false) {
        self.machine = machine
        self.login = login
        self.password = password
        self.isDefault = isDefault
    }
}

/// 최소 netrc 파서/시리얼라이저(machine/login/password + `default` fallback). 다른 `machine` 항목과 `default`
/// 블록은 **보존**하고 대상만 갱신/제거한다. 표준 netrc 값에는 공백이 없으므로 토큰을 공백으로 분리해 처리한다.
/// `macdef`/`account`/주석/따옴표 값 등은 충실히 round-trip하지 못하므로, 그런 구성이 있는 파일은 ``NetrcFile``이
/// 수정을 **거부**한다(do-no-harm — ``Netrc/hasUnsupportedConstructs(_:)``). 그런 환경에선 `--netrc`로 전용 파일을 쓴다.
public enum Netrc {
    public static func parse(_ text: String) -> [NetrcMachine] {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var machines: [NetrcMachine] = []
        var name: String?
        var isDefault = false
        var login = ""
        var password = ""
        func flush() {
            if isDefault {
                // `default` 블록(이름 없는 fallback)은 다른 도구가 의존할 수 있으므로 **보존**한다(이전엔 버려짐).
                machines.append(NetrcMachine(machine: "", login: login, password: password, isDefault: true))
            } else if let name, !name.isEmpty {
                machines.append(NetrcMachine(machine: name, login: login, password: password))
            }
            name = nil; isDefault = false; login = ""; password = ""
        }
        var index = 0
        while index < tokens.count {
            switch tokens[index] {
            case "machine":
                flush()
                index += 1
                name = index < tokens.count ? tokens[index] : ""
            case "default":
                flush()
                isDefault = true
            case "login":
                index += 1
                login = index < tokens.count ? tokens[index] : ""
            case "password":
                index += 1
                password = index < tokens.count ? tokens[index] : ""
            case "account", "macdef":
                index += 1   // 값 토큰 1개 건너뜀
            default:
                break
            }
            index += 1
        }
        flush()
        return machines
    }

    public static func serialize(_ machines: [NetrcMachine]) -> String {
        func block(_ m: NetrcMachine) -> String {
            let header = m.isDefault ? "default" : "machine \(m.machine)"
            return "\(header)\n    login \(m.login)\n    password \(m.password)\n"
        }
        // netrc 규약상 `default`(어떤 host에도 매칭되는 fallback)는 마지막에 와야 한다 — 비-default 먼저, default 뒤에.
        let ordered = machines.filter { !$0.isDefault } + machines.filter { $0.isDefault }
        return ordered.map(block).joined(separator: "\n")
    }

    /// 대상 machine을 추가/갱신한다. host는 대소문자 무시 비교하며, 같은 host의 **모든** 기존 항목을 제거하고
    /// 새 항목을 더한다(중복이 여럿이어도 전부 교체 — 토큰 로테이션 완전성). `default`·다른 host 항목은 보존한다.
    public static func upsert(_ machines: [NetrcMachine], machine: String, login: String, password: String) -> [NetrcMachine] {
        let entry = NetrcMachine(machine: machine, login: login, password: password)
        // firstIndex로 첫 항목만 바꾸면 중복 항목에 옛 토큰이 남아 로테이션이 불완전해지고, 다른 netrc 파서가
        // stale 중복을 집을 수 있다 → 같은 host(대소문자 무시) 항목을 전부 제거한 뒤 새 항목을 추가한다.
        return machines.filter { !sameHost($0.machine, machine) } + [entry]
    }

    public static func remove(_ machines: [NetrcMachine], machine: String) -> [NetrcMachine] {
        // 대소문자 무시 제거 — 혼합 대소문자(예: `Registry.X`)로 저장된 자격증명도 logout이 확실히 지운다.
        machines.filter { !sameHost($0.machine, machine) }
    }

    /// 두 netrc machine(호스트) 이름이 같은지 — host는 **대소문자 무시**로 비교한다(`default`의 빈 이름은 서로만 일치).
    static func sameHost(_ a: String, _ b: String) -> Bool {
        a.caseInsensitiveCompare(b) == .orderedSame
    }

    /// 이 파서가 충실히 round-trip하지 못하는 비표준 구성(`macdef` 매크로·`account` 필드·`#` 주석·따옴표 값·
    /// 대문자 키워드)을 포함하는지. 포함 시 ``NetrcFile``은 수정을 **거부**해 다른 도구의 자격증명을 조용히 손상시키지
    /// 않는다. curl는 키워드를 대소문자 무시로 인식하므로(`MACHINE`/`LOGIN`…), 소문자만 아는 이 파서가 그런 파일을
    /// 빈 목록으로 파싱해 기존 자격증명을 통째로 덮어쓰지 않도록 대문자/혼합 키워드도 거부 대상에 포함한다.
    static let keywords: Set<String> = ["machine", "default", "login", "password", "account", "macdef"]
    public static func hasUnsupportedConstructs(_ text: String) -> Bool {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.contains("macdef") || tokens.contains("account") { return true }
        if text.contains("\"") { return true }   // 따옴표 값은 공백 분리 파서가 보존하지 못한다.
        // `#` 주석은 줄머리(`#...`)뿐 아니라 inline(`machine x  # note`)으로도 등장 — 토큰 머리가 '#'면 거부한다
        // (파서가 주석 토큰을 무시·소실시키므로 do-no-harm). netrc 표준엔 주석이 없지만 일부 도구가 둔다.
        if tokens.contains(where: { $0.hasPrefix("#") }) { return true }
        // 대문자/혼합 키워드(`MACHINE`/`Login`…): curl는 유효로 보지만 이 파서는 못 읽어 자격증명을 잃을 수 있다.
        if tokens.contains(where: { $0 != $0.lowercased() && keywords.contains($0.lowercased()) }) { return true }
        return false
    }
}

/// 레지스트리 자격증명 보조.
public enum RegistryCredentials {
    /// 레지스트리 URL/호스트 입력에서 **netrc machine 키(호스트)**를 추출한다. URL이면 host를, scheme 없는
    /// `host[:port]/path`면 첫 세그먼트의 host를 본다. netrc는 hostname으로만 매칭하므로 **포트·경로는 버린다**.
    public static func host(from registry: String) -> String {
        let trimmed = registry.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed) {
            if let host = url.host, !host.isEmpty { return host }
            // `://`(authority 의도)가 있는데 host가 비면 malformed URL(`https://`, `https:///v1`) → 빈 문자열을
            // 반환해 save/remove의 blank-host 가드가 거부하게 한다(`machine https:` 같은 무효 항목 작성 방지).
            // (`localhost:8080`처럼 `://` 없는 host:port는 아래 schemeless 경로로 처리 — URL이 scheme로 오인해도.)
            if trimmed.contains("://") { return "" }
        }
        // scheme 없는 입력(예: `localhost:8080`, `host/path`): 첫 경로 세그먼트의 host에서 포트를 제거한다 —
        // 포트를 남기면 netrc machine 키가 `localhost:8080`이 되어 SwiftPM/curl(hostname `localhost`)이 못 찾는다.
        let firstSegment = trimmed.split(separator: "/").first.map(String.init) ?? trimmed
        let host = stripPort(firstSegment)
        // 공백을 포함한 host는 무효(netrc machine 키에 공백 불가) → 빈 문자열로 거부 유도.
        return host.contains(where: { $0.isWhitespace }) ? "" : host
    }

    /// `host:port`에서 후행 숫자 포트를 제거한다(IPv6 `[..]:port` 대괄호 표기 포함). 대괄호 없는 raw IPv6
    /// 리터럴(콜론 2개 이상)은 포트가 아니므로 그대로 둔다. 그 외 포트가 아니면 원형 유지.
    static func stripPort(_ hostPort: String) -> String {
        // IPv6 대괄호 표기: `[::1]:8080` 또는 `[::1]` → `::1`.
        if hostPort.hasPrefix("["), let close = hostPort.firstIndex(of: "]") {
            return String(hostPort[hostPort.index(after: hostPort.startIndex)..<close])
        }
        // 대괄호 없는 raw IPv6 리터럴(`::1`, `2001:db8::1`)은 콜론이 2개 이상 — 포트로 오인하지 않고 그대로 둔다
        // (IPv6에 포트를 붙이려면 반드시 대괄호가 필요하므로 단일 콜론만 host:port로 처리한다).
        guard hostPort.filter({ $0 == ":" }).count == 1, let colon = hostPort.lastIndex(of: ":") else {
            return hostPort
        }
        // 단일 콜론 뒤가 비어 있지 않고 전부 숫자면 포트로 보고 제거(hostname엔 ':'가 없다).
        let portPart = hostPort[hostPort.index(after: colon)...]
        if !portPart.isEmpty, portPart.allSatisfy(\.isNumber) {
            return String(hostPort[..<colon])
        }
        return hostPort
    }
}

/// netrc 파일 I/O 오류.
public enum NetrcError: Error, CustomStringConvertible {
    /// 자격증명 파일 쓰기(0600 임시 파일 생성 또는 원자적 교체) 실패.
    case writeFailed(String)
    /// 자동 수정으로 보존할 수 없는 비표준 구성(macdef/account/주석/따옴표)을 포함해 수정을 거부함.
    case unsupportedFormat(String)
    /// 기존 파일이 존재하나 읽을 수 없어(권한/소유권/깨진 바이트) 덮어쓰기를 거부함(기존 자격증명 손실 방지).
    case unreadable(String)
    /// 빈/공백 host로 save/remove를 시도함 — 빈 `machine` 항목 작성과 `remove("")`의 `default` 블록 오삭제를 방지.
    case blankHost
    public var description: String {
        switch self {
        case .writeFailed(let path):
            return "netrc 파일을 쓸 수 없습니다: \(path)"
        case .unsupportedFormat(let path):
            return "netrc 파일에 자동 수정으로 보존할 수 없는 구성(macdef/account/주석/따옴표)이 있어 수정을 거부합니다: " +
                "\(path). --netrc로 전용 파일을 지정하거나 파일을 직접 편집하세요."
        case .unreadable(let path):
            return "기존 netrc 파일을 읽을 수 없어(권한/손상 가능) 덮어쓰기를 거부합니다: \(path). " +
                "권한을 확인하거나 --netrc로 다른 경로를 지정하세요."
        case .blankHost:
            return "레지스트리 호스트가 비어 있습니다. --registry로 유효한 호스트(또는 URL)를 지정하세요."
        }
    }
}

/// netrc 파일 I/O. 평문 토큰은 **파일에만 0600 권한으로** 저장하고 stdout/로그에 절대 출력하지 않는다.
public struct NetrcFile: Sendable {
    public let path: String

    public init(path: String) { self.path = path }

    /// 기본 경로 `~/.netrc`. **HOME 환경변수를 우선**한다(아래 코어 참고).
    public static var defaultPath: String {
        defaultPath(home: ProcessInfo.processInfo.environment["HOME"])
    }

    /// `defaultPath`의 테스트 가능한 코어. curl `--netrc` 규약과 일치하도록 `HOME`이 설정돼 있으면 그것을 쓴다 —
    /// CI/컨테이너에서 HOME 재정의가 흔하고, Linux의 passwd 기반 `homeDirectoryForCurrentUser`는 HOME과 무관하게
    /// `/root` 등을 반환해 다운스트림 netrc 소비자(SwiftPM/curl)가 읽는 파일과 어긋나거나 격리 실행에서 실제 계정
    /// 홈에 토큰을 쓸 수 있다. `HOME`이 비었을 때만 Foundation 홈으로 폴백한다.
    static func defaultPath(home: String?) -> String {
        if let home, !home.isEmpty {
            return home + "/.netrc"
        }
        return FileManager.default.homeDirectoryForCurrentUser.path + "/.netrc"
    }

    public func machines() -> [NetrcMachine] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return Netrc.parse(text)
    }

    public func password(forMachine machine: String) -> String? {
        machines().first(where: { $0.machine == machine })?.password
    }

    /// 대상 machine 자격증명을 저장한다(다른 항목 보존, 파일 0600). 빈 host·읽기 실패·보존 불가 구성이면 거부한다.
    public func save(machine: String, login: String, password: String) throws {
        try Self.requireNonBlankHost(machine)
        let text = try readExistingOrNil()
        if let text, Netrc.hasUnsupportedConstructs(text) { throw NetrcError.unsupportedFormat(path) }
        let updated = Netrc.upsert(text.map(Netrc.parse) ?? [], machine: machine, login: login, password: password)
        try write(updated)
    }

    /// 빈/공백 host를 거부한다 — `save`는 빈 `machine` 항목을, `remove("")`는 `default`(machine=="") 블록을 잘못
    /// 지운다(do-no-harm). 정상 host는 ``RegistryCredentials/host(from:)``가 비어 있지 않게 준다.
    private static func requireNonBlankHost(_ machine: String) throws {
        guard !machine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NetrcError.blankHost
        }
    }

    /// 대상 machine 자격증명을 제거한다. 빈 host·읽기 실패·보존 불가 구성이면 거부하고, 매칭 항목이 없으면 **파일을
    /// 건드리지 않는다**(no-op logout이 빈 netrc를 만들거나 무관 파일을 재작성하지 않도록).
    public func remove(machine: String) throws {
        try Self.requireNonBlankHost(machine)
        let text = try readExistingOrNil()
        // 보존 불가 구성(macdef/account/주석/따옴표/대문자 키워드) 검사를 **no-op 판정보다 먼저** 한다 — 그러지
        // 않으면 따옴표/대문자로 머신 이름이 우리 파서와 어긋나 매칭 0건이 되고, 자격증명이 남았는데도 no-op으로
        // 빠져나가 logout이 성공으로 잘못 보고된다(do-no-harm). save는 이미 쓰기 전에 같은 검사를 한다.
        if let text, Netrc.hasUnsupportedConstructs(text) { throw NetrcError.unsupportedFormat(path) }
        let current = text.map(Netrc.parse) ?? []
        let updated = Netrc.remove(current, machine: machine)
        guard updated.count != current.count else { return }   // no-op: 매칭 항목 없음 → 파일 미생성/미변경
        try write(updated)
    }

    /// 기존 파일 내용을 읽어 반환한다. 파일이 없으면 nil(새로 쓰기 OK). **존재하지만 읽지 못하면**(권한/소유권/
    /// 깨진 바이트) `unreadable`로 거부한다 — `try?`로 []를 반환하면 save/remove가 빈 파일을 rename해 기존
    /// 자격증명을 전부 잃는다(do-no-harm). 보존 불가 구성(macdef 등) 검사는 호출부가 **실제 쓰기 직전**에 한다.
    private func readExistingOrNil() throws -> String? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw NetrcError.unreadable(path)
        }
        return text
    }

    private func write(_ machines: [NetrcMachine]) throws {
        let data = Data(Netrc.serialize(machines).utf8)
        let fm = FileManager.default
        let directory = (path as NSString).deletingLastPathComponent
        let tempPath = (directory.isEmpty ? "." : directory) + "/.netrc-\(UUID().uuidString).tmp"
        // 시크릿은 **0600 파일에만** 둔다: 0600으로 임시 파일을 먼저 만들고 토큰을 기록한 뒤, 같은 디렉터리에서
        // rename(2)로 원자적으로 교체한다. (`Data.write(.atomic)` 후 chmod 방식은 umask 022에서 잠깐 group/world
        // 읽기 가능 창이 생기고, chmod가 실패하면 영구히 노출된다.) rename은 임시 파일의 0600 권한을 보존한다.
        guard fm.createFile(atPath: tempPath, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw NetrcError.writeFailed(path)
        }
        let renamed = tempPath.withCString { tmp in path.withCString { dst in rename(tmp, dst) } }
        guard renamed == 0 else {
            try? fm.removeItem(atPath: tempPath)
            throw NetrcError.writeFailed(path)
        }
    }
}
