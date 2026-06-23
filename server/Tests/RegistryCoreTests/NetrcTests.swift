import Foundation
import Testing
@testable import RegistryCore

/// netrc 자격증명 저장(#52 `swiftregistry login/logout` 코어). 파싱·시리얼라이즈·다른 항목 보존·파일 0600 권한·
/// host 추출을 검증한다. 토큰은 파일에만 0600으로 저장되고 어디에도 출력되지 않는다.
@Suite("Netrc 자격증명")
struct NetrcTests {
    private func tempPath() -> String {
        FileManager.default.temporaryDirectory.appendingPathComponent("netrc-\(UUID().uuidString)").path
    }

    @Test("parse/serialize 라운드트립")
    func roundTrip() {
        let text = """
        machine registry.swiftregistry.io
            login token
            password swr_abc123

        machine github.com
            login mona
            password ghp_xyz
        """
        let machines = Netrc.parse(text)
        #expect(machines.count == 2)
        #expect(machines.first(where: { $0.machine == "registry.swiftregistry.io" })?.password == "swr_abc123")
        #expect(machines.first(where: { $0.machine == "github.com" })?.login == "mona")
        // 재파싱 동치.
        #expect(Netrc.parse(Netrc.serialize(machines)) == machines)
    }

    @Test("upsert는 추가·교체하고 다른 항목을 보존한다")
    func upsert() {
        let base = [NetrcMachine(machine: "github.com", login: "mona", password: "ghp")]
        let added = Netrc.upsert(base, machine: "registry.x.io", login: "token", password: "swr_1")
        #expect(added.count == 2)
        let replaced = Netrc.upsert(added, machine: "registry.x.io", login: "token", password: "swr_2")
        #expect(replaced.count == 2)
        #expect(replaced.first(where: { $0.machine == "registry.x.io" })?.password == "swr_2")
        #expect(replaced.first(where: { $0.machine == "github.com" })?.password == "ghp", "다른 항목 보존")
    }

    @Test("remove는 대상만 제거한다")
    func remove() {
        let machines = [
            NetrcMachine(machine: "registry.x.io", login: "token", password: "swr"),
            NetrcMachine(machine: "github.com", login: "mona", password: "ghp"),
        ]
        let after = Netrc.remove(machines, machine: "registry.x.io")
        #expect(after.map(\.machine) == ["github.com"])
    }

    @Test("NetrcFile.save는 0600 권한으로 저장하고 토큰을 읽을 수 있다")
    func fileSavePermissions() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let file = NetrcFile(path: path)
        try file.save(machine: "registry.x.io", login: "token", password: "swr_secret")

        #expect(file.password(forMachine: "registry.x.io") == "swr_secret")
        let perms = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        #expect(perms?.int16Value == 0o600, "자격증명 파일은 0600이어야 한다")
    }

    @Test("NetrcFile은 다른 자격증명을 보존하며 갱신/제거한다")
    func filePreservesOthers() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // 사용자의 기존 github 자격증명을 시드.
        try "machine github.com\n    login mona\n    password ghp_keep\n".write(toFile: path, atomically: true, encoding: .utf8)

        let file = NetrcFile(path: path)
        try file.save(machine: "registry.x.io", login: "token", password: "swr_1")
        #expect(file.password(forMachine: "github.com") == "ghp_keep", "다른 자격증명 보존")
        #expect(file.password(forMachine: "registry.x.io") == "swr_1")

        try file.remove(machine: "registry.x.io")
        #expect(file.password(forMachine: "registry.x.io") == nil)
        #expect(file.password(forMachine: "github.com") == "ghp_keep", "로그아웃이 다른 자격증명을 지우지 않는다")
    }

    @Test("host 추출: 호스트/URL/경로")
    func hostExtraction() {
        #expect(RegistryCredentials.host(from: "registry.swiftregistry.io") == "registry.swiftregistry.io")
        #expect(RegistryCredentials.host(from: "https://registry.swiftregistry.io/v1") == "registry.swiftregistry.io")
        #expect(RegistryCredentials.host(from: "http://localhost:8080") == "localhost")
        #expect(RegistryCredentials.host(from: "  registry.x.io  ") == "registry.x.io")
    }
}
