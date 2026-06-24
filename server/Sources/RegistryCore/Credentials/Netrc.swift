import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// netrc의 한 `machine` 항목(login/password). SwiftPM 레지스트리 인증(netrc)과 호환된다. `default`(이름 없는
/// fallback) 블록도 이 타입으로 표현하며(`isDefault == true`, `machine`은 빈 문자열) 라운드트립에서 보존한다.
public struct NetrcMachine: Equatable, Sendable {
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
/// `macdef`/주석 등 비표준 블록은 보존하지 않으므로(도구 관리형 netrc 가정), 매크로를 쓰는 파일에는 `--netrc`로
/// 전용 경로를 지정하길 권장한다.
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

    /// 대상 machine을 추가/갱신한다(기존 동일 machine은 교체, 순서·다른 항목 보존).
    public static func upsert(_ machines: [NetrcMachine], machine: String, login: String, password: String) -> [NetrcMachine] {
        let entry = NetrcMachine(machine: machine, login: login, password: password)
        if let i = machines.firstIndex(where: { $0.machine == machine }) {
            var copy = machines; copy[i] = entry; return copy
        }
        return machines + [entry]
    }

    public static func remove(_ machines: [NetrcMachine], machine: String) -> [NetrcMachine] {
        machines.filter { $0.machine != machine }
    }
}

/// 레지스트리 자격증명 보조.
public enum RegistryCredentials {
    /// 레지스트리 URL/호스트 입력에서 **netrc machine 키(호스트)**를 추출한다. URL이면 host를, scheme 없는
    /// `host[:port]/path`면 첫 세그먼트의 host를 본다. netrc는 hostname으로만 매칭하므로 **포트·경로는 버린다**.
    public static func host(from registry: String) -> String {
        let trimmed = registry.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let host = url.host, !host.isEmpty { return host }
        // scheme 없는 입력(예: `localhost:8080`, `host/path`): 첫 경로 세그먼트의 host에서 포트를 제거한다 —
        // 포트를 남기면 netrc machine 키가 `localhost:8080`이 되어 SwiftPM/curl(hostname `localhost`)이 못 찾는다.
        let firstSegment = trimmed.split(separator: "/").first.map(String.init) ?? trimmed
        return stripPort(firstSegment)
    }

    /// `host:port`에서 후행 숫자 포트를 제거한다(IPv6 `[..]:port` 대괄호 표기 포함). 포트가 아니면 원형 유지.
    static func stripPort(_ hostPort: String) -> String {
        // IPv6 대괄호 표기: `[::1]:8080` 또는 `[::1]` → `::1`.
        if hostPort.hasPrefix("["), let close = hostPort.firstIndex(of: "]") {
            return String(hostPort[hostPort.index(after: hostPort.startIndex)..<close])
        }
        // `host:port` — 마지막 ':' 뒤가 비어 있지 않고 전부 숫자면 포트로 보고 제거(hostname엔 ':'가 없다).
        if let colon = hostPort.lastIndex(of: ":") {
            let portPart = hostPort[hostPort.index(after: colon)...]
            if !portPart.isEmpty, portPart.allSatisfy(\.isNumber) {
                return String(hostPort[..<colon])
            }
        }
        return hostPort
    }
}

/// netrc 파일 I/O 오류.
public enum NetrcError: Error, CustomStringConvertible {
    /// 자격증명 파일 쓰기(0600 임시 파일 생성 또는 원자적 교체) 실패.
    case writeFailed(String)
    public var description: String {
        switch self { case .writeFailed(let path): return "netrc 파일을 쓸 수 없습니다: \(path)" }
    }
}

/// netrc 파일 I/O. 평문 토큰은 **파일에만 0600 권한으로** 저장하고 stdout/로그에 절대 출력하지 않는다.
public struct NetrcFile: Sendable {
    public let path: String

    public init(path: String) { self.path = path }

    /// 기본 경로 `~/.netrc`.
    public static var defaultPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + "/.netrc"
    }

    public func machines() -> [NetrcMachine] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return Netrc.parse(text)
    }

    public func password(forMachine machine: String) -> String? {
        machines().first(where: { $0.machine == machine })?.password
    }

    /// 대상 machine 자격증명을 저장한다(다른 항목 보존, 파일 0600).
    public func save(machine: String, login: String, password: String) throws {
        let updated = Netrc.upsert(machines(), machine: machine, login: login, password: password)
        try write(updated)
    }

    /// 대상 machine 자격증명을 제거한다. 없으면 무변경.
    public func remove(machine: String) throws {
        try write(Netrc.remove(machines(), machine: machine))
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
