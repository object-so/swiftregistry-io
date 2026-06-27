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

    @Test("host 추출: 호스트/URL/경로/포트")
    func hostExtraction() {
        #expect(RegistryCredentials.host(from: "registry.swiftregistry.io") == "registry.swiftregistry.io")
        #expect(RegistryCredentials.host(from: "https://registry.swiftregistry.io/v1") == "registry.swiftregistry.io")
        #expect(RegistryCredentials.host(from: "http://localhost:8080") == "localhost")
        #expect(RegistryCredentials.host(from: "  registry.x.io  ") == "registry.x.io")
        // scheme 없는 host:port — netrc는 hostname으로 매칭하므로 포트를 떼어낸다(#52 Codex).
        #expect(RegistryCredentials.host(from: "localhost:8080") == "localhost")
        #expect(RegistryCredentials.host(from: "registry.x.io:8443/v1") == "registry.x.io")
        // IPv6 대괄호 표기.
        #expect(RegistryCredentials.host(from: "[::1]:8080") == "::1")
        // 대괄호 없는 raw IPv6 리터럴은 포트로 오인하지 않고 그대로 둔다(#52 Codex).
        #expect(RegistryCredentials.host(from: "::1") == "::1")
        #expect(RegistryCredentials.host(from: "2001:db8::1") == "2001:db8::1")
    }

    @Test("macdef 등 보존 불가 구성이 있으면 수정을 거부한다(do-no-harm)")
    func refusesUnsupportedNetrc() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // macdef 매크로를 포함한 netrc — 우리 파서가 보존하지 못하므로 수정 거부.
        try """
        machine github.com
            login mona
            password ghp
        macdef init
            cd /tmp

        """.write(toFile: path, atomically: true, encoding: .utf8)

        let file = NetrcFile(path: path)
        #expect(throws: NetrcError.self) {
            try file.save(machine: "registry.x.io", login: "token", password: "swr")
        }
        #expect(throws: NetrcError.self) {
            try file.remove(machine: "github.com")
        }
        // 거부 시 파일은 손대지 않아 원본 macdef/자격증명이 그대로 남는다.
        let raw = try String(contentsOfFile: path, encoding: .utf8)
        #expect(raw.contains("macdef init"))
        #expect(raw.contains("ghp"))
    }

    @Test("표준 machine 항목만 있으면 거부하지 않고 정상 수정된다")
    func allowsStandardNetrc() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try "machine github.com\n    login mona\n    password ghp\n".write(toFile: path, atomically: true, encoding: .utf8)
        let file = NetrcFile(path: path)
        try file.save(machine: "registry.x.io", login: "token", password: "swr")
        #expect(file.password(forMachine: "registry.x.io") == "swr")
        #expect(file.password(forMachine: "github.com") == "ghp")
    }

    @Test("parse는 default 블록을 보존하고 serialize는 마지막에 둔다")
    func defaultRoundTrip() {
        let text = """
        default
            login anon
            password fallback
        machine registry.x.io
            login token
            password swr_1
        """
        let machines = Netrc.parse(text)
        #expect(machines.contains(where: { $0.isDefault && $0.password == "fallback" }))
        #expect(machines.contains(where: { $0.machine == "registry.x.io" }))
        // serialize는 default(어떤 host에도 매칭되는 fallback)를 마지막에 둔다.
        let serialized = Netrc.serialize(machines)
        #expect(serialized.range(of: "machine registry.x.io")!.lowerBound < serialized.range(of: "default")!.lowerBound)
        // 라운드트립 동치.
        #expect(Netrc.parse(serialized).contains(where: { $0.isDefault && $0.password == "fallback" }))
    }

    @Test("login/logout은 기존 default fallback 자격증명을 보존한다")
    func preservesDefaultEntry() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // 사용자의 기존 default(fallback) + github 자격증명을 시드.
        try """
        machine github.com
            login mona
            password ghp_keep
        default
            login anonymous
            password fallback_pw
        """.write(toFile: path, atomically: true, encoding: .utf8)

        let file = NetrcFile(path: path)
        try file.save(machine: "registry.x.io", login: "token", password: "swr_1")
        #expect(file.machines().first(where: { $0.isDefault })?.password == "fallback_pw", "login이 default fallback 보존")
        #expect(file.password(forMachine: "github.com") == "ghp_keep")
        #expect(file.password(forMachine: "registry.x.io") == "swr_1")

        try file.remove(machine: "registry.x.io")
        #expect(file.machines().first(where: { $0.isDefault })?.login == "anonymous", "logout이 default를 보존")
        #expect(file.password(forMachine: "github.com") == "ghp_keep")
    }

    @Test("느슨한 권한(0644) 파일을 덮어써도 0600이 된다")
    func overwriteTightensPermissions() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // 0644(group/world 읽기 가능)로 미리 만든 파일을 시드.
        try "machine github.com\n    login mona\n    password ghp\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)

        let file = NetrcFile(path: path)
        try file.save(machine: "registry.x.io", login: "token", password: "swr_secret")
        let perms = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        #expect(perms?.int16Value == 0o600, "덮어쓰기 후에도 0600(0600 임시 파일을 rename으로 교체)")
    }

    @Test("host는 대소문자 무시로 교체·제거된다")
    func caseInsensitiveHost() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // 혼합 대소문자로 저장된 자격증명(예: 사용자가 수동 편집했거나 --registry에 대문자 호스트).
        try "machine Registry.SwiftRegistry.IO\n    login token\n    password swr_old\n".write(toFile: path, atomically: true, encoding: .utf8)
        let file = NetrcFile(path: path)

        // upsert: 대소문자만 다른 host로 저장하면 중복을 만들지 않고 기존 항목을 교체한다.
        try file.save(machine: "registry.swiftregistry.io", login: "token", password: "swr_new")
        #expect(file.machines().filter { Netrc.sameHost($0.machine, "registry.swiftregistry.io") }.count == 1, "대소문자 차이로 중복 생성 안 함")
        #expect(file.password(forMachine: "registry.swiftregistry.io") == "swr_new")

        // remove: 소문자 logout이 혼합 대소문자 자격증명을 확실히 지운다.
        try file.remove(machine: "registry.swiftregistry.io")
        #expect(file.machines().contains(where: { Netrc.sameHost($0.machine, "registry.swiftregistry.io") }) == false, "logout이 대소문자 무관하게 제거")
    }

    @Test("inline 주석이 있는 netrc는 수정을 거부한다")
    func refusesInlineComment() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // 줄 끝 inline 주석 — 파서가 보존하지 못하므로 거부해야 한다(이전엔 줄머리 주석만 거부했다).
        try "machine github.com\n    login mona\n    password ghp  # personal token\n".write(toFile: path, atomically: true, encoding: .utf8)
        let file = NetrcFile(path: path)
        #expect(throws: NetrcError.self) {
            try file.save(machine: "registry.x.io", login: "token", password: "swr")
        }
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("# personal token"), "거부 시 원본(주석 포함) 보존")
    }

    @Test("읽을 수 없는 기존 netrc는 덮어쓰지 않고 거부한다")
    func refusesUnreadableNetrc() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // 유효 UTF-8이 아닌 바이트 → String(contentsOfFile:encoding:.utf8) 실패 = '읽기 불가'. (권한 기반은 root에서
        // 우회되므로 사용자 무관하게 결정적인 invalid-UTF-8로 검증.) try?로 []를 반환하면 기존 자격증명을 전부 잃는다.
        let invalid = Data([0xC0, 0xC1, 0xFE, 0xFF])
        try invalid.write(to: URL(fileURLWithPath: path))
        let file = NetrcFile(path: path)
        #expect(throws: NetrcError.self) {
            try file.save(machine: "registry.x.io", login: "token", password: "swr")
        }
        #expect(throws: NetrcError.self) {
            try file.remove(machine: "github.com")
        }
        // 거부 시 원본 바이트가 그대로 — 덮어쓰지 않는다(자격증명 손실 방지).
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == invalid, "읽기 실패 시 파일을 건드리지 않는다")
    }

    @Test("upsert는 같은 host의 모든 중복 항목을 교체한다")
    func upsertReplacesAllDuplicates() {
        // 같은 host(대소문자 차이 포함) 중복이 둘 — login은 전부 교체해야 한다(로테이션 완전성).
        let base = [
            NetrcMachine(machine: "registry.x.io", login: "token", password: "old1"),
            NetrcMachine(machine: "github.com", login: "mona", password: "ghp"),
            NetrcMachine(machine: "Registry.X.IO", login: "token", password: "old2"),
        ]
        let after = Netrc.upsert(base, machine: "registry.x.io", login: "token", password: "new")
        let matches = after.filter { Netrc.sameHost($0.machine, "registry.x.io") }
        #expect(matches.count == 1, "중복을 전부 제거하고 새 항목 하나만 남긴다")
        #expect(matches.first?.password == "new")
        #expect(after.first(where: { $0.machine == "github.com" })?.password == "ghp", "다른 host 보존")
    }

    @Test("빈/공백 host는 save·remove를 거부하고 default를 지키지 않는다")
    func rejectsBlankHost() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // default fallback이 있는 netrc — remove("")가 default(machine=="")를 잘못 지우면 안 된다.
        try "machine github.com\n    login mona\n    password ghp\ndefault\n    login anon\n    password fb\n".write(toFile: path, atomically: true, encoding: .utf8)
        let file = NetrcFile(path: path)
        #expect(throws: NetrcError.self) { try file.save(machine: "", login: "token", password: "swr") }
        #expect(throws: NetrcError.self) { try file.save(machine: "   ", login: "token", password: "swr") }
        #expect(throws: NetrcError.self) { try file.remove(machine: "") }
        // 거부됐으므로 default fallback + github 자격증명이 그대로 남는다.
        #expect(file.machines().first(where: { $0.isDefault })?.password == "fb", "remove(\"\")가 default를 지우지 않는다")
        #expect(file.password(forMachine: "github.com") == "ghp")
    }

    @Test("scheme만 있고 host가 없는 malformed URL은 빈 host를 반환해 거부를 유도한다")
    func malformedSchemeURLYieldsBlankHost() {
        // `https://`·`https:///v1`은 authority 의도(`://`)가 있으나 host가 없다 → "" 반환. blank-host 가드가
        // 거부해 `machine https:` 같은 무효 netrc 항목을 만들지 않는다(#52 Codex R5).
        #expect(RegistryCredentials.host(from: "https://") == "")
        #expect(RegistryCredentials.host(from: "https:///v1") == "")
    }

    @Test("매칭 항목이 없는 logout은 파일을 생성/재작성하지 않는다(no-op)")
    func logoutNoOpDoesNotWriteFile() throws {
        // (a) 파일이 아예 없을 때 logout → 빈 netrc를 새로 만들지 않는다.
        let missing = tempPath()
        defer { try? FileManager.default.removeItem(atPath: missing) }
        try NetrcFile(path: missing).remove(machine: "registry.x.io")
        #expect(FileManager.default.fileExists(atPath: missing) == false, "없는 파일에 logout해도 파일을 만들지 않는다")

        // (b) 다른 host만 있는 파일에 logout → 재작성하지 않으므로 비정규화 원본(단일 라인) 바이트가 그대로 남는다
        //     (no-op이 아니라 재작성했다면 serialize가 멀티라인으로 정규화해 바이트가 달라진다).
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let original = "machine github.com login mona password ghp\n"
        try original.write(toFile: path, atomically: true, encoding: .utf8)
        try NetrcFile(path: path).remove(machine: "registry.x.io")
        #expect(try String(contentsOfFile: path, encoding: .utf8) == original, "매칭 없는 logout은 재작성하지 않고 원본을 보존")
    }

    @Test("defaultPath는 HOME 환경변수를 우선하고, 비었으면 폴백한다")
    func defaultPathHonorsHome() {
        // curl --netrc 규약: HOME이 설정돼 있으면 그 아래 .netrc(CI/컨테이너의 HOME 재정의 존중).
        #expect(NetrcFile.defaultPath(home: "/custom/home") == "/custom/home/.netrc")
        // HOME이 nil/빈 문자열이면 Foundation 홈으로 폴백(경로는 환경의존이라 접미사만 확인).
        #expect(NetrcFile.defaultPath(home: nil).hasSuffix("/.netrc"))
        #expect(NetrcFile.defaultPath(home: "").hasSuffix("/.netrc"))
    }

    @Test("대문자/혼합 키워드 netrc는 수정을 거부한다(curl는 대소문자 무시 인식)")
    func refusesUppercaseKeywords() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // curl는 유효로 보지만 우리 파서는 소문자만 안다 — save가 빈 목록으로 파싱해 이 자격증명을 통째로 덮어쓰면
        // 안 된다(do-no-harm). MACHINE/LOGIN/PASSWORD 대문자 키워드 → 거부.
        try "MACHINE github.com\n    LOGIN mona\n    PASSWORD ghp_keep\n".write(toFile: path, atomically: true, encoding: .utf8)
        let file = NetrcFile(path: path)
        #expect(throws: NetrcError.self) {
            try file.save(machine: "registry.x.io", login: "token", password: "swr")
        }
        #expect(throws: NetrcError.self) {
            try file.remove(machine: "github.com")
        }
        // 거부 시 원본(대문자 키워드 자격증명)이 그대로 보존된다.
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("ghp_keep"))
    }

    @Test("따옴표 머신 이름 netrc는 logout(no-op)으로 새지 않고 거부된다")
    func refusesQuotedMachineBeforeNoOp() throws {
        let path = tempPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        // curl가 받아들이는 따옴표 머신 이름 — 우리 파서는 따옴표를 이름 일부로 봐서 매칭 0건이 된다. 이때
        // unsupported 검사가 no-op 판정보다 먼저 와야 logout이 성공으로 잘못 보고되지 않는다(자격증명 잔존 방지).
        try "machine \"registry.swiftregistry.io\"\n    login token\n    password swr_keep\n".write(toFile: path, atomically: true, encoding: .utf8)
        let file = NetrcFile(path: path)
        #expect(throws: NetrcError.self) {
            try file.remove(machine: "registry.swiftregistry.io")
        }
        // 거부됐으므로 따옴표 자격증명이 파일에 그대로 남는다(no-op로 빠져나가 성공 보고하지 않는다).
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("swr_keep"))
    }
}
