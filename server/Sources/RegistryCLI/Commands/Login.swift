import ArgumentParser
import Foundation
import RegistryCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// macOS에서 SwiftPM은 레지스트리 인증에 netrc보다 Keychain을 우선할 수 있다(사용자가 netrc를 강제하지 않으면).
/// 이 명령은 netrc만 변경하므로, 같은 호스트의 오래된 Keychain 항목이 있으면 그 값이 계속 쓰일 수 있음을 stderr로
/// 경고한다(다른 플랫폼에서는 아무것도 하지 않는다).
func warnMacOSKeychain(host: String, action: String) {
    #if os(macOS)
    let note = "참고(macOS): SwiftPM은 레지스트리 인증에 netrc보다 Keychain을 우선할 수 있습니다. 이 명령은 netrc만 " +
        "\(action)하므로 '\(host)'의 기존 Keychain 항목이 있으면 SwiftPM이 그 값을 계속 쓸 수 있습니다 — 필요하면 " +
        "Keychain 항목을 직접 갱신/제거하거나 SwiftPM이 netrc를 쓰도록 구성하세요.\n"
    FileHandle.standardError.write(Data(note.utf8))
    #endif
}

/// `swift package-registry set`으로만 구성한 레지스트리는 netrc만으로 Bearer 인증이 모호할 수 있다 — SE-0378의
/// login 흐름은 `~/.swiftpm/configuration/registries.json`의 `authentication.<host>.type`도 갱신한다. 이 명령은
/// netrc만 쓰므로 그런 구성에선 SwiftPM이 토큰을 안 보내 resolution이 401일 수 있음을 stderr로 안내한다
/// (registries.json 직접 갱신은 후속 이슈 #181로 분리). 모든 플랫폼.
func warnSwiftPMRegistryConfig(host: String) {
    let note = "참고: `swift package-registry set`으로 추가한 레지스트리는 SwiftPM이 Bearer 토큰을 보내려면 " +
        "~/.swiftpm/configuration/registries.json의 authentication.\(host).type = \"token\" 설정이 추가로 필요할 수 " +
        "있습니다(없으면 resolution이 401). `swift package-registry login`을 쓰거나 그 설정을 확인하세요.\n"
    FileHandle.standardError.write(Data(note.utf8))
}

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
        warnMacOSKeychain(host: host, action: "갱신")
        warnSwiftPMRegistryConfig(host: host)
    }

    /// 토큰 입력 소스(우선순위): **`--token-stdin` 명시 시 stdin 우선** → 그 외엔 `SWIFTREGISTRY_TOKEN` → 대화형
    /// 프롬프트. `--token-stdin`을 env보다 우선하는 이유: 플래그가 명시되면 사용자는 stdin을 의도한 것이며, env에
    /// 남은 오래된 토큰이 로테이션/스크립트 로그인에서 조용히 저장되는 것을 막아야 한다(help 문구와도 일치).
    /// env/stdin은 에코되지 않아 비대화형/CI에 안전하고, 대화형 프롬프트는 **터미널 에코를 꺼서** 토큰을 가린다.
    static func readToken(stdin: Bool) throws -> String {
        if stdin {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let env = ProcessInfo.processInfo.environment["SWIFTREGISTRY_TOKEN"], !env.isEmpty {
            return env.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        FileHandle.standardError.write(Data("레지스트리 API 토큰 입력(CI/비대화형은 --token-stdin/SWIFTREGISTRY_TOKEN 권장): ".utf8))
        return (Self.readSecretNoEcho() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 대화형 비밀 입력: stdin이 TTY면 **터미널 에코를 끄고** 한 줄을 읽어 토큰이 화면/스크롤백에 남지 않게 한다.
    /// TTY가 아니거나(파이프) termios 제어가 실패하면 평범한 `readLine()`으로 폴백한다(이미 비대화형이라 에코 위험 낮음).
    static func readSecretNoEcho() -> String? {
        // 전역 가변 `stdin`(FILE*) 참조는 Swift 6 strict concurrency에서 거부되므로 상수 fd 0(STDIN_FILENO)을 쓴다.
        let fd = STDIN_FILENO
        guard isatty(fd) == 1 else { return readLine() }
        var original = termios()
        guard tcgetattr(fd, &original) == 0 else { return readLine() }
        var noEcho = original
        noEcho.c_lflag &= ~tcflag_t(ECHO)
        guard tcsetattr(fd, TCSAFLUSH, &noEcho) == 0 else { return readLine() }
        defer {
            var restore = original
            _ = tcsetattr(fd, TCSAFLUSH, &restore)
        }
        let line = readLine()
        // 에코가 꺼져 사용자의 Enter 줄바꿈이 화면에 안 보이므로 개행을 보정한다.
        FileHandle.standardError.write(Data("\n".utf8))
        return line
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
        warnMacOSKeychain(host: host, action: "제거")
    }
}
