import Foundation

/// 생성·병합을 모두 계획한 뒤 호출자가 적용한다. 토큰 값은 입력받지 않는다.
public enum JFrogSetup {
    public static func plan(connection: JFrogConfigGenerator.Connection, scopes: [String],
                            mirrors: [JFrogConfigGenerator.Mirror], configurationDirectory: String,
                            now: Date, io: FileSafetyIO) throws -> [FileWritePlan] {
        func existing(_ name: String) throws -> Data? {
            let path = (configurationDirectory as NSString).appendingPathComponent(name)
            if io.isSymlink(path) { throw FileSafetyError.symlinkNotSupported(path) }
            let bytes = io.readBytesIfExists(path)
            if bytes == nil, io.exists(path) { throw FileSafetyError.unreadable(path) }
            return bytes
        }
        let registries = try JFrogConfigGenerator.registries(for: connection, scopes: scopes,
            into: existing("registries.json").map(RegistriesConfiguration.parse) ?? RegistriesConfiguration())
        var contents = [("registries.json", try registries.serialized())]
        if !mirrors.isEmpty {
            let bytes = try existing("mirrors.json")
            if bytes != nil {
                let path = (configurationDirectory as NSString).appendingPathComponent("mirrors.json")
                guard MirrorSetup.doctor(path: path, io: io).isHealthy else { throw ConfigurationError.notAnObject }
            }
            let config = try JFrogConfigGenerator.mirrors(mirrors,
                into: bytes.map(MirrorsConfiguration.parse) ?? MirrorsConfiguration())
            contents.append(("mirrors.json", try config.serialized()))
        }
        return try contents.map { name, bytes in
            try FileSafety.plan(path: (configurationDirectory as NSString).appendingPathComponent(name),
                                newContents: String(decoding: bytes, as: UTF8.self), now: now, io: io)
        }
    }
}
