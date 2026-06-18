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
