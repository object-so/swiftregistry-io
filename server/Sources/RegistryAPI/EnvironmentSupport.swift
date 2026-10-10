import Foundation
import Vapor

/// 지원하지 않는 환경 이름이 주어졌을 때 fail-fast 하기 위한 오류.
public struct UnsupportedEnvironmentError: Error, CustomStringConvertible {
    public let value: String
    public var description: String {
        "지원하지 않는 환경 '\(value)'. 허용 값: development|dev, production|prod, testing|test."
    }
}

/// 실행 환경을 결정한다. 우선순위: 명시값(CLI --env) > SWIFTREGISTRY_ENV(정본 변수) >
/// Vapor 기본 detect(VAPOR_ENV/--env) > development.
/// 명시값/SWIFTREGISTRY_ENV가 주어졌는데 알 수 없는 값이면 조용히 development로 떨어지지 않고 throw 한다
/// (예: `SWIFTREGISTRY_ENV=prodction` 오타가 production을 무력화하는 것을 방지).
/// `arguments`는 commandName 하나로 고정해 Vapor가 ArgumentParser 하위 명령 인자를 잘못 해석하지 않게 한다.
public func makeEnvironment(commandName: String, explicit: String? = nil) throws -> Environment {
    if let raw = explicit ?? Environment.get("SWIFTREGISTRY_ENV"), !raw.isEmpty {
        switch raw.lowercased() {
        case "development", "dev":
            return Environment(name: "development", arguments: [commandName])
        case "production", "prod":
            return Environment(name: "production", arguments: [commandName])
        case "testing", "test":
            return Environment(name: "testing", arguments: [commandName])
        default:
            throw UnsupportedEnvironmentError(value: raw)
        }
    }
    // 둘 다 미설정이면 Vapor 기본 detect(VAPOR_ENV 등)로 폴백.
    return try Environment.detect(arguments: [commandName])
}

/// `*_FILE` 규약 처리 실패. **조용히 폴백하지 않기 위해** 오류로 올린다.
public struct SecretFileError: Error, CustomStringConvertible {
    public let variable: String
    public let path: String
    public let reason: String
    public var description: String {
        "\(variable)_FILE=\(path) 를 읽을 수 없습니다(\(reason)). "
            + "환경변수 \(variable) 로 조용히 폴백하지 않습니다 — 의도하지 않은 값으로 기동하는 것을 막기 위해서입니다."
    }
}

/// 시크릿을 **파일에서** 읽는다(`*_FILE` 규약). `<NAME>_FILE` 이 있으면 그 경로의 내용을 값으로 쓰고,
/// 없으면 기존 환경변수 `<NAME>` 으로 폴백한다(무중단 전환).
///
/// 🔴 **왜 파일인가.** 컨테이너 environment 에 실린 시크릿은 Docker 소켓에 접근할 수 있으면 누구나
/// `docker inspect` 로 평문으로 읽는다. Docker 는 environment 를 감추는 수단을 제공하지 않으므로
/// compose 계층에서는 해결이 불가능하다(#320). 파일로 주입하면 그 경로는 마운트 권한이 통제한다.
///
/// 🔴 **`<NAME>_FILE` 이 지정됐는데 읽을 수 없으면 환경변수로 폴백하지 않고 throw 한다.**
/// 폴백하면 "파일을 쓰기로 했는데 실제로는 옛 환경변수 값(또는 nil)으로 기동"하는 상태가 조용히
/// 만들어진다. 운영자는 파일 기반으로 전환했다고 믿는데 아니다 — 판정 불가는 "없음"이 아니다.
///
/// 파일 내용의 **끝 개행만** 제거한다(`echo secret > file` 이 흔하다). 공백은 시크릿의 일부일 수
/// 있으므로 건드리지 않는다.
/// - Returns: 값이 없거나 빈 문자열이면 `nil`(기존 `nonEmptyEnv` 와 동일한 의미).
public func secretEnv(_ name: String, environment: [String: String] = ProcessInfo.processInfo.environment) throws -> String? {
    if let path = environment["\(name)_FILE"], !path.isEmpty {
        let contents: String
        do {
            contents = try String(contentsOfFile: path, encoding: .utf8)
        } catch {
            throw SecretFileError(variable: name, path: path, reason: "\(error)")
        }
        var value = contents
        // 🔴 Swift 에서 `"\r\n"` 은 **하나의 Character**(확장 grapheme cluster)다. `hasSuffix("\n")` 도
        // `hasSuffix("\r")` 도 false 가 되어 CRLF 파일에서는 아무것도 제거되지 않는다 —
        // 값 끝에 보이지 않는 문자가 남아 인증이 조용히 실패한다. 마지막 Character 로 판정한다.
        while let last = value.last, last == "\n" || last == "\r" || last == "\r\n" { value.removeLast() }
        guard !value.isEmpty else {
            throw SecretFileError(variable: name, path: path, reason: "내용이 비어 있음")
        }
        return value
    }
    guard let value = environment[name], !value.isEmpty else { return nil }
    return value
}
