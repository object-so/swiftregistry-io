import Foundation
import Testing
@testable import RegistryCore

/// #181 — registries.json `authentication.<host>.type="token"`(SE-0378) upsert/remove(모델) + 파일 플로우(do-no-harm)를 검증한다.
@Suite("SwiftPM registries.json authentication (SE-0378)")
struct SwiftPMRegistryAuthTests {

    // MARK: - 모델(RegistriesConfiguration.authentication)

    @Test("setAuthentication은 type=token을 upsert하고 다른 host·미지 키를 보존한다")
    func setAuthenticationUpsertsAndPreserves() throws {
        var config = try RegistriesConfiguration.parse(Data("""
        {"registries":{},"authentication":{"other.example.com":{"type":"basic","futureKey":1}},"version":1}
        """.utf8))
        try config.setAuthentication(host: "reg.example.com")
        #expect(config.authenticationType(host: "reg.example.com") == "token")
        #expect(config.authenticationType(host: "REG.EXAMPLE.COM") == "token", "host 조회는 대소문자 무시")
        #expect(config.authenticationType(host: "other.example.com") == "basic", "다른 host 보존")
        #expect(config.root["authentication"]?["other.example.com"]?["futureKey"]?.intValue == 1, "다른 host의 미지 키 보존")
    }

    @Test("setAuthentication은 기존 host 항목의 미지 키를 보존하고 type만 갱신하며 케이스 중복을 collapse한다")
    func setAuthenticationPreservesEntryUnknownKeys() throws {
        var config = try RegistriesConfiguration.parse(Data("""
        {"authentication":{"Reg.Example.com":{"type":"basic","loginAPIPath":"/login"}},"version":1}
        """.utf8))
        try config.setAuthentication(host: "reg.example.com")
        #expect(config.authenticationType(host: "reg.example.com") == "token")
        #expect(config.root["authentication"]?["Reg.Example.com"]?["loginAPIPath"]?.stringValue == "/login", "항목 내 미지 키 보존")
        let dupes = config.root["authentication"]?.objectValue?.keys.filter { $0.caseInsensitiveCompare("reg.example.com") == .orderedSame }.count
        #expect(dupes == 1, "케이스 변형 collapse(중복 키 없음)")
    }

    @Test("removeAuthentication은 host를 제거하고 다른 host를 보존한다(대소문자 무시)")
    func removeAuthenticationRemovesHost() throws {
        var config = try RegistriesConfiguration.parse(Data("""
        {"authentication":{"reg.example.com":{"type":"token"},"other.example.com":{"type":"token"}},"version":1}
        """.utf8))
        config.removeAuthentication(host: "REG.example.com")
        #expect(config.authenticationType(host: "reg.example.com") == nil)
        #expect(config.authenticationType(host: "other.example.com") == "token", "다른 host 보존")
    }

    @Test("잘못된 host(scheme/경로/자격증명/공백)는 거부되고, bare host[:port]는 허용된다")
    func rejectsInvalidHost() {
        var config = RegistriesConfiguration()
        #expect(throws: ConfigurationError.self) { try config.setAuthentication(host: "") }
        #expect(throws: ConfigurationError.self) { try config.setAuthentication(host: "https://reg.example.com") }
        #expect(throws: ConfigurationError.self) { try config.setAuthentication(host: "reg.example.com/path") }
        #expect(throws: ConfigurationError.self) { try config.setAuthentication(host: "user@reg.example.com") }
        #expect(throws: ConfigurationError.self) { try config.setAuthentication(host: "reg example.com") }
        #expect(throws: Never.self) { try config.setAuthentication(host: "reg.example.com") }
        #expect(throws: Never.self) { try config.setAuthentication(host: "reg.example.com:8443") }
    }

    @Test("authentication.type은 비밀이 아니다 — token 선언만, password/secret/bearer를 만들지 않는다")
    func setAuthenticationDoesNotInjectSecret() throws {
        var config = RegistriesConfiguration()
        try config.setAuthentication(host: "reg.example.com")
        let lower = String(decoding: try config.serialized(), as: UTF8.self).lowercased()
        #expect(lower.contains("\"type\""), "type 키 존재")
        #expect(lower.contains("token"), "type 값 token")
        #expect(!lower.contains("password"))
        #expect(!lower.contains("secret"))
        #expect(!lower.contains("bearer"))
    }

    // MARK: - 파일 플로우(SwiftPMRegistryAuth, in-memory io — do-no-harm)

    @Test("login: 파일 없으면 authentication.<host>.type=token 으로 생성한다")
    func loginCreatesFile() throws {
        let io = MemIO()
        let path = "/home/u/.swiftpm/configuration/registries.json"
        let plan = try SwiftPMRegistryAuth.run(host: "reg.example.com", action: .login, path: path, now: Self.now, io: io)
        #expect(plan.action == .create)
        let written = try RegistriesConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.authenticationType(host: "reg.example.com") == "token")
    }

    @Test("login: 기존 파일의 다른 host·registries를 보존하며 upsert하고 백업을 만든다")
    func loginPreservesExisting() throws {
        let io = MemIO()
        let path = "/cfg/registries.json"
        io.files[path] = """
        {"registries":{"[default]":{"url":"https://packages.example.com"}},"authentication":{"other.host":{"type":"token"}},"version":1}
        """
        let plan = try SwiftPMRegistryAuth.run(host: "reg.example.com", action: .login, path: path, now: Self.now, io: io)
        #expect(plan.action == .update)
        #expect(plan.backupPath != nil, "update는 원본 백업 생성")
        let written = try RegistriesConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.authenticationType(host: "reg.example.com") == "token")
        #expect(written.authenticationType(host: "other.host") == "token", "다른 host 보존")
        #expect(written.registryURL(scope: nil) == "https://packages.example.com", "registries 보존")
    }

    @Test("logout: host 항목을 제거하고 다른 host를 보존한다")
    func logoutRemoves() throws {
        let io = MemIO()
        let path = "/cfg/registries.json"
        io.files[path] = """
        {"authentication":{"reg.example.com":{"type":"token"},"other.host":{"type":"token"}},"version":1}
        """
        let plan = try SwiftPMRegistryAuth.run(host: "reg.example.com", action: .logout, path: path, now: Self.now, io: io)
        #expect(plan.action == .update)
        let written = try RegistriesConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.authenticationType(host: "reg.example.com") == nil)
        #expect(written.authenticationType(host: "other.host") == "token")
    }

    @Test("logout: 파일이 없으면 아무것도 만들지 않는다(no-op)")
    func logoutNoFileIsNoop() throws {
        let io = MemIO()
        let path = "/cfg/registries.json"
        let plan = try SwiftPMRegistryAuth.run(host: "reg.example.com", action: .logout, path: path, now: Self.now, io: io)
        #expect(plan.action == .unchanged)
        #expect(io.files[path] == nil, "빈 파일을 생성하지 않는다")
    }

    @Test("login: 기존 파일이 JSON 객체가 아니면 거부하고 덮어쓰지 않는다(do-no-harm)")
    func loginRefusesMalformed() throws {
        let io = MemIO()
        let path = "/cfg/registries.json"
        io.files[path] = "not json at all {{"
        #expect(throws: (any Error).self) {
            try SwiftPMRegistryAuth.run(host: "reg.example.com", action: .login, path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == "not json at all {{", "원본 미변경(덮어쓰지 않음)")
    }

    @Test("login: 이미 token이면 unchanged(멱등, 백업·쓰기 없음)")
    func loginIdempotent() throws {
        let io = MemIO()
        let path = "/cfg/registries.json"
        _ = try SwiftPMRegistryAuth.run(host: "reg.example.com", action: .login, path: path, now: Self.now, io: io)
        let plan = try SwiftPMRegistryAuth.run(host: "reg.example.com", action: .login, path: path, now: Self.now, io: io)
        #expect(plan.action == .unchanged)
    }

    static let now = Date(timeIntervalSince1970: 0)
}

/// 인메모리 ``FileSafetyIO`` — #181 파일 플로우를 디스크 없이 결정적으로 검증한다.
final class MemIO: FileSafetyIO, @unchecked Sendable {
    var files: [String: String] = [:]
    var symlinks: Set<String> = []

    func readIfExists(_ path: String) -> String? { files[path] }
    func exists(_ path: String) -> Bool { files[path] != nil }
    func isSymlink(_ path: String) -> Bool { symlinks.contains(path) }
    func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws {
        if exclusive, files[path] != nil { throw FileSafetyError.writeFailed(path) }
        files[path] = contents
    }
    func copy(from source: String, to destination: String) throws {
        guard files[destination] == nil else { throw FileSafetyError.backupWouldOverwrite(destination) }
        files[destination] = files[source]
    }
    func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T { try body() }
}
