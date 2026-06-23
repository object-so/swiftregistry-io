import Foundation

/// netrc의 한 `machine` 항목(login/password). SwiftPM 레지스트리 인증(netrc)과 호환된다.
public struct NetrcMachine: Equatable, Sendable {
    public let machine: String
    public let login: String
    public let password: String

    public init(machine: String, login: String, password: String) {
        self.machine = machine
        self.login = login
        self.password = password
    }
}

/// 최소 netrc 파서/시리얼라이저(machine/login/password). 다른 `machine` 항목은 보존하고 대상만 갱신/제거한다.
/// 표준 netrc 값에는 공백이 없으므로 토큰을 공백으로 분리해 처리한다. `macdef`/주석 등 비표준 블록은 보존하지
/// 않으므로(도구 관리형 netrc 가정), 사용자가 macro를 쓰는 파일에는 전용 경로를 권장한다.
public enum Netrc {
    public static func parse(_ text: String) -> [NetrcMachine] {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var machines: [NetrcMachine] = []
        var name: String?
        var login = ""
        var password = ""
        func flush() {
            if let name, !name.isEmpty { machines.append(NetrcMachine(machine: name, login: login, password: password)) }
            name = nil; login = ""; password = ""
        }
        var index = 0
        while index < tokens.count {
            switch tokens[index] {
            case "machine":
                flush()
                index += 1
                name = index < tokens.count ? tokens[index] : ""
            case "login":
                index += 1
                login = index < tokens.count ? tokens[index] : ""
            case "password":
                index += 1
                password = index < tokens.count ? tokens[index] : ""
            case "default":
                // default 블록은 관리 대상이 아니다 — 이름 없는 항목으로 흘려보내 flush가 버린다.
                flush()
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
        machines.map { "machine \($0.machine)\n    login \($0.login)\n    password \($0.password)\n" }
            .joined(separator: "\n")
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
    /// `host/path`면 첫 세그먼트를, 그 외엔 트림한 문자열을 host로 본다. netrc는 host로 매칭하므로 포트/경로는 버린다.
    public static func host(from registry: String) -> String {
        let trimmed = registry.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let host = url.host, !host.isEmpty { return host }
        return trimmed.split(separator: "/").first.map(String.init) ?? trimmed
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
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        // 자격증명 파일은 소유자만 읽기/쓰기(0600) — SwiftPM도 느슨한 권한의 netrc를 거부할 수 있다.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }
}
