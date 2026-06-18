import Vapor

/// 저장소 정본 변수 `SWIFTREGISTRY_ENV`(.env.example/.envrc에 문서화)를 Vapor `Environment`로 매핑한다.
/// 설정돼 있으면 그것을 우선하고, 없으면 Vapor 기본 detect(`VAPOR_ENV`/`--env`)로 폴백한다.
/// `arguments`는 commandName 하나로 고정해 Vapor가 ArgumentParser 하위 명령 인자를 잘못 해석하지 않게 한다.
public func makeEnvironment(commandName: String) throws -> Environment {
    if let raw = Environment.get("SWIFTREGISTRY_ENV"), !raw.isEmpty {
        let canonical: String
        switch raw.lowercased() {
        case "production", "prod":
            canonical = "production"
        case "testing", "test":
            canonical = "testing"
        default:
            canonical = "development"
        }
        return Environment(name: canonical, arguments: [commandName])
    }
    return try Environment.detect(arguments: [commandName])
}
