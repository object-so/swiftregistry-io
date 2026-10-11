import Foundation

/// 생성·병합을 모두 계획한 뒤 호출자가 적용한다. 토큰 값은 입력받지 않는다.
public enum JFrogSetup {
    public static func plan(connection: JFrogConfigGenerator.Connection, scopes: [String],
                            mirrors: [JFrogConfigGenerator.Mirror], configurationDirectory: String,
                            now: Date, io: FileSafetyIO) throws -> [FileWritePlan] {
        func path(_ name: String) -> String { (configurationDirectory as NSString).appendingPathComponent(name) }
        func existing(_ name: String) throws -> Data? {
            if io.isSymlink(path(name)) { throw FileSafetyError.symlinkNotSupported(path(name)) }
            let bytes = io.readBytesIfExists(path(name))
            if bytes == nil, io.exists(path(name)) { throw FileSafetyError.unreadable(path(name)) }
            return bytes
        }
        // (이름, 병합에 쓴 기존 내용, 새 내용)
        var files: [(name: String, snapshot: Data?, contents: Data)] = []

        let registriesSnapshot = try existing("registries.json")
        let current = try registriesSnapshot.map(RegistriesConfiguration.parse) ?? RegistriesConfiguration()
        // 기존 파일이 SwiftPM 이 읽지 못하는 형태면 병합하지 않는다. 병합은 알 수 없는 키를 보존하므로, 그런 파일에
        // 항목을 더해 «완료»라고 해도 SwiftPM 은 여전히 그 파일을 읽지 못한다(mirrors.json 의 사전 점검과 같은 이유).
        if registriesSnapshot != nil { try requireLoadableBySwiftPM(current) }
        let registries = try JFrogConfigGenerator.registries(for: connection, scopes: scopes, into: current)
        files.append(("registries.json", registriesSnapshot, try registries.serialized()))

        if !mirrors.isEmpty {
            let bytes = try existing("mirrors.json")
            if bytes != nil {
                guard MirrorSetup.doctor(path: path("mirrors.json"), io: io).isHealthy else { throw ConfigurationError.notAnObject }
            }
            let config = try JFrogConfigGenerator.mirrors(mirrors,
                into: bytes.map(MirrorsConfiguration.parse) ?? MirrorsConfiguration())
            files.append(("mirrors.json", bytes, try config.serialized()))
        }
        return try files.map { file in
            let plan = try FileSafety.plan(path: path(file.name),
                                           newContents: String(decoding: file.contents, as: UTF8.self), now: now, io: io)
            // 🔴 새 내용은 위에서 읽은 내용(snapshot)으로 만들었다. `FileSafety.plan` 은 파일을 **다시** 읽어 그것을
            // 적용 시점의 비교 기준(`expectedExisting`)으로 삼는다. 두 읽기 사이에 다른 프로세스가 파일을 고쳤다면,
            // 기준은 새 내용인데 우리가 쓰려는 것은 옛 내용에서 만든 것이다 — 적용 단계의 비교는 통과하고 그 편집을
            // 덮어쓴다. 계획이 본 내용이 병합에 쓴 내용과 같은지 여기서 확인한다.
            let merged = file.snapshot.map { String(decoding: $0, as: UTF8.self) }
            let seen: String? = switch plan.action {
            case .create: nil
            case .update: plan.expectedExisting
            case .unchanged: plan.newContents
            }
            guard seen == merged else { throw FileSafetyError.concurrentModification(plan.path) }
            return plan
        }
    }

    /// SwiftPM 이 `registries.json` 을 읽을 때 요구하는 형태: `version` 은 1, `registries` 는 항목마다 문자열 `url` 을 가진
    /// 객체, `authentication`(있으면)은 항목마다 `type` 이 `basic` 또는 `token` 인 객체.
    static func requireLoadableBySwiftPM(_ configuration: RegistriesConfiguration) throws {
        let root = configuration.root
        guard root["version"] == .int(RegistriesConfiguration.currentVersion) else { throw ConfigurationError.notAnObject }
        if let registries = root["registries"] {
            guard let entries = registries.objectValue else { throw ConfigurationError.notAnObject }
            for entry in entries.values {
                guard case .string? = entry.objectValue?["url"] else { throw ConfigurationError.notAnObject }
            }
        }
        if let authentication = root["authentication"] {
            guard let entries = authentication.objectValue else { throw ConfigurationError.malformedAuthentication }
            for entry in entries.values {
                guard case .string(let type)? = entry.objectValue?["type"], ["basic", "token"].contains(type) else {
                    throw ConfigurationError.malformedAuthentication
                }
            }
        }
    }
}
