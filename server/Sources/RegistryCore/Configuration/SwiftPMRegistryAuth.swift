import Foundation

/// `swiftregistry login`/`logout`이 SwiftPM `registries.json`의 `authentication.<host>.type = "token"`(SE-0378)을
/// **do-no-harm**으로 관리하는 순수 플로우(#181). 파일 I/O는 ``FileSafetyIO``로 주입받아 결정적 단위 테스트가 가능하다
/// (#56~#58과 동일 패턴).
///
/// **do-no-harm 불변식**:
///  - 기존 파일이 있으나 JSON 객체로 파싱되지 않으면 **거부**(throw)하고 절대 덮어쓰지 않는다.
///  - 실제 쓰기는 ``FileSafety``(백업 + 원자적 쓰기 + CAS)를 통해서만 한다 — 다른 host·미지 키를 보존한다.
///  - logout은 파일이 없으면 아무것도 만들지 않는다(빈 config 신규 생성 금지).
///
/// **비밀 비포함**: `type`은 "이 host는 토큰 인증"이라는 비밀 아닌 선언일 뿐 — 토큰 평문은 여기 쓰지 않는다(netrc/keychain).
public enum SwiftPMRegistryAuth {
    public enum Action: Sendable { case login, logout }

    /// `~/.swiftpm/configuration/registries.json` — SwiftPM 사용자-레벨 구성 파일 기본 경로.
    public static var defaultConfigPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".swiftpm/configuration/registries.json").path
    }

    /// login이면 `authentication.<host>.type="token"` upsert, logout이면 그 host 항목 제거하는 파일 쓰기 **계획**을 만든다
    /// (디스크 미변경). 기존 파일이 JSON 객체로 파싱되지 않으면 거부(throw)한다. 파일이 없고 logout이면 no-op(`.unchanged`).
    public static func plan(host: String, action: Action, path: String, now: Date, io: FileSafetyIO) throws -> FileWritePlan {
        let existing = io.readIfExists(path)
        if existing == nil, io.exists(path) {
            throw FileSafetyError.unreadable(path)   // 존재하나 못 읽음 — create로 오분류해 백업 없이 덮어쓰는 것 방지
        }
        if existing == nil, action == .logout {
            // 제거할 파일이 없다 — 빈 registries.json을 새로 만들지 않는다.
            return FileWritePlan(path: path, action: .unchanged, backupPath: nil, diff: "", newContents: "")
        }
        var config = try existing.map { try RegistriesConfiguration.parse(Data($0.utf8)) } ?? RegistriesConfiguration()
        switch action {
        case .login:  try config.setAuthentication(host: host, type: "token")
        case .logout: config.removeAuthentication(host: host)
        }
        let newContents = String(decoding: try config.serialized(), as: UTF8.self)
        return try FileSafety.plan(path: path, newContents: newContents, now: now, io: io)
    }

    /// ``plan(host:action:path:now:io:)``을 만들고 ``FileSafety/apply(_:io:)``로 적용한다. 적용된 계획을 돌려준다
    /// (호출자가 `action`으로 사용자에게 요약 출력할 수 있도록).
    @discardableResult
    public static func run(host: String, action: Action, path: String, now: Date, io: FileSafetyIO) throws -> FileWritePlan {
        let plan = try plan(host: host, action: action, path: path, now: now, io: io)
        try FileSafety.apply(plan, io: io)
        return plan
    }
}
