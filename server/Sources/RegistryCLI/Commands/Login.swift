import ArgumentParser
import Foundation
import RegistryCore

/// `swiftregistry login` — 레지스트리 API 토큰을 netrc(0600)에 저장해 SwiftPM/CLI가 인증 요청을 보내게 한다.
/// 토큰은 **절대 stdout/로그에 출력하지 않는다**(파일에만 0600으로). SwiftPM 레지스트리 netrc 규약과 호환된다.
struct Login: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "login",
        abstract: "레지스트리 API 토큰을 netrc(0600)에 저장한다(토큰 미출력)."
    )

    @ArgumentParser.Option(name: .long, help: "레지스트리 URL 또는 호스트.")
    var registry: String = "registry.swiftregistry.io"

    @ArgumentParser.Flag(name: .long,
        help: "토큰을 stdin에서 읽는다(프로세스 인자 노출 방지). 미지정 시 SWIFTREGISTRY_TOKEN 또는 대화형 입력.")
    var tokenStdin: Bool = false

    @ArgumentParser.Option(name: .long, help: "netrc 파일 경로(기본 ~/.netrc).")
    var netrc: String?

    func run() throws {
        let host = RegistryCredentials.host(from: registry)
        let token = try Self.readToken(stdin: tokenStdin)
        guard !token.isEmpty else {
            throw ValidationError("토큰이 비어 있습니다. SWIFTREGISTRY_TOKEN 또는 --token-stdin으로 제공하세요.")
        }
        let file = NetrcFile(path: netrc ?? NetrcFile.defaultPath)
        // netrc login은 `token`(SwiftPM 레지스트리 Bearer 토큰 관례), password에 토큰 평문.
        try file.save(machine: host, login: "token", password: token)
        print("'\(host)' 토큰을 저장했습니다(\(file.path), 0600). 토큰은 출력하지 않습니다.")
    }

    /// 토큰 입력 소스: `SWIFTREGISTRY_TOKEN` → (`--token-stdin`) stdin 전체 → 대화형 프롬프트. env/stdin은 에코되지
    /// 않으므로 비대화형/CI에 안전하다(대화형은 에코될 수 있으니 비밀 입력엔 env/stdin 권장).
    static func readToken(stdin: Bool) throws -> String {
        if let env = ProcessInfo.processInfo.environment["SWIFTREGISTRY_TOKEN"], !env.isEmpty {
            return env.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if stdin {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        FileHandle.standardError.write(Data("레지스트리 API 토큰 입력(CI/비대화형은 --token-stdin/SWIFTREGISTRY_TOKEN 권장): ".utf8))
        return (readLine() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// `swiftregistry logout` — 저장된 레지스트리 자격증명을 netrc에서 제거한다(다른 machine 항목은 보존).
struct Logout: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "logout",
        abstract: "저장된 레지스트리 자격증명을 netrc에서 제거한다."
    )

    @ArgumentParser.Option(name: .long, help: "레지스트리 URL 또는 호스트.")
    var registry: String = "registry.swiftregistry.io"

    @ArgumentParser.Option(name: .long, help: "netrc 파일 경로(기본 ~/.netrc).")
    var netrc: String?

    func run() throws {
        let host = RegistryCredentials.host(from: registry)
        let file = NetrcFile(path: netrc ?? NetrcFile.defaultPath)
        try file.remove(machine: host)
        print("'\(host)' 자격증명을 제거했습니다(\(file.path)).")
    }
}
