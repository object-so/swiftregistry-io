import Foundation
import Testing
@testable import RegistryCore

/// 파일 안전 쓰기 primitives(#58) — stub IO로 plan/apply/dry-run/diff/데이터보존·견고성을 결정적 검증 + 실제 FileManager 통합.
@Suite("파일 안전 쓰기")
struct FileSafetyTests {
    /// 테스트용 인메모리 IO. `store`=읽을 수 있는 파일, `unreadablePaths`=존재하나 못 읽음, `symlinks`=심볼릭 링크.
    /// 백업은 기존 파일을 덮어쓰지 않는다(copy가 충돌 시 throw). 단일 스레드 전용.
    private final class StubIO: FileSafetyIO, @unchecked Sendable {
        var store: [String: String]
        var unreadablePaths: Set<String>
        var symlinks: Set<String>
        var writes: [(path: String, contents: String)] = []
        var copies: [(from: String, to: String)] = []
        init(_ store: [String: String] = [:], unreadable: Set<String> = [], symlinks: Set<String> = []) {
            self.store = store; self.unreadablePaths = unreadable; self.symlinks = symlinks
        }
        func readIfExists(_ path: String) -> String? { store[path] }
        func exists(_ path: String) -> Bool { store[path] != nil || unreadablePaths.contains(path) }
        func isSymlink(_ path: String) -> Bool { symlinks.contains(path) }
        func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws {
            if exclusive, store[path] != nil { throw FileSafetyError.writeFailed(path) }   // 배타적 생성: 이미 있으면 실패
            writes.append((path, contents)); store[path] = contents
        }
        func copy(from source: String, to destination: String) throws {
            guard store[destination] == nil else { throw FileSafetyError.backupWouldOverwrite(destination) }
            copies.append((source, destination)); store[destination] = store[source]
        }
        func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T { try body() }   // 단일 스레드 테스트: 직접 실행
    }

    private let epoch = Date(timeIntervalSince1970: 0)   // 1970-01-01T00:00:00Z → 결정적 백업 경로

    @Test("대상이 없으면 create(백업 없음), 동일하면 unchanged, 다르면 update(타임스탬프 백업)")
    func planClassifiesActions() throws {
        let create = try FileSafety.plan(path: "/c/registries.json", newContents: "{\"v\":1}", now: epoch, io: StubIO())
        #expect(create.action == .create)
        #expect(create.backupPath == nil)

        let same = "{\"version\":1}"
        let unchanged = try FileSafety.plan(path: "/u/registries.json", newContents: same, now: epoch, io: StubIO(["/u/registries.json": same]))
        #expect(unchanged.action == .unchanged)
        #expect(unchanged.backupPath == nil)
        #expect(unchanged.diff.isEmpty)

        let update = try FileSafety.plan(path: "/x/registries.json", newContents: "{\"version\":2}", now: epoch, io: StubIO(["/x/registries.json": "{\"version\":1}"]))
        #expect(update.action == .update)
        #expect(update.backupPath == "/x/registries.json.19700101T000000Z.bak", "결정적 타임스탬프 백업 경로: \(update.backupPath ?? "nil")")
    }

    @Test("diff가 추가/제거 라인을 정확히, 파일 순서로 표시한다")
    func diffShowsAddedAndRemovedLinesInOrder() throws {
        let plan = try FileSafety.plan(path: "/x", newContents: "a\nB\nc\nd", now: epoch, io: StubIO(["/x": "a\nb\nc"]))
        #expect(plan.diff.contains("- b"), "제거 라인: \(plan.diff)")
        #expect(plan.diff.contains("+ B"), "추가 라인: \(plan.diff)")
        #expect(plan.diff.contains("+ d"), "추가 라인: \(plan.diff)")
        #expect(!plan.diff.contains("a"), "변경 없는 라인은 diff에 없어야: \(plan.diff)")

        // 여러 제거 라인은 파일 순서(위→아래)로 출력한다(removals를 역순 출력하지 않음 — P3).
        let multi = try FileSafety.plan(path: "/m", newContents: "a\nd", now: epoch, io: StubIO(["/m": "a\nb\nc\nd"]))
        let removeB = multi.diff.range(of: "- b")
        let removeC = multi.diff.range(of: "- c")
        #expect(removeB != nil && removeC != nil)
        #expect(removeB!.lowerBound < removeC!.lowerBound, "제거 라인은 파일 순서여야: \(multi.diff)")
    }

    @Test("dry-run diff는 기존 config의 민감 값(토큰·userinfo)을 가린다(P2)")
    func diffRedactsSensitiveValues() throws {
        // 기존 config의 토큰이 바뀌면 diff에 평문 토큰이 노출되면 안 된다.
        let io = StubIO(["/x/registries.json": "{\n  \"token\": \"ghp_SECRET\"\n}"])
        let plan = try FileSafety.plan(path: "/x/registries.json", newContents: "{\n  \"token\": \"ghp_NEW\"\n}", now: epoch, io: io)
        #expect(!plan.diff.contains("ghp_SECRET"), "기존 토큰 노출 금지: \(plan.diff)")
        #expect(!plan.diff.contains("ghp_NEW"), "신규 토큰도 가려야: \(plan.diff)")
        #expect(plan.diff.contains("가려짐"), "민감 라인은 마스킹: \(plan.diff)")
        // userinfo URL의 자격증명도 마스킹.
        let masked = FileSafety.redactDiffLine("  \"url\": \"https://user:pw@host\"")
        #expect(masked.contains("***@") && !masked.contains("user:pw"), "userinfo 마스킹: \(masked)")
    }

    @Test("dry-run: plan만 계산하면 디스크(IO)가 전혀 변경되지 않는다")
    func dryRunDoesNotTouchDisk() throws {
        let io = StubIO(["/x/registries.json": "{\"version\":1}"])
        _ = try FileSafety.plan(path: "/x/registries.json", newContents: "{\"version\":2}", now: epoch, io: io)
        #expect(io.writes.isEmpty, "dry-run은 쓰지 않아야")
        #expect(io.copies.isEmpty, "dry-run은 백업도 만들지 않아야")
        #expect(io.store["/x/registries.json"] == "{\"version\":1}", "원본 보존")
    }

    @Test("apply: create는 백업 없이 쓰고, update는 백업 복사 후 쓰고, unchanged는 no-op")
    func applyPerformsBackupAndAtomicWrite() throws {
        let createIO = StubIO()
        let createPlan = try FileSafety.plan(path: "/c/r.json", newContents: "NEW", now: epoch, io: createIO)
        try FileSafety.apply(createPlan, io: createIO)
        #expect(createIO.copies.isEmpty)
        #expect(createIO.store["/c/r.json"] == "NEW")

        let updateIO = StubIO(["/x/r.json": "OLD"])
        let updatePlan = try FileSafety.plan(path: "/x/r.json", newContents: "NEW", now: epoch, io: updateIO)
        try FileSafety.apply(updatePlan, io: updateIO)
        #expect(updateIO.copies.first?.to == updatePlan.backupPath)
        #expect(updateIO.store[updatePlan.backupPath!] == "OLD", "백업은 원본 내용 보존")
        #expect(updateIO.store["/x/r.json"] == "NEW", "원본 경로는 신규 내용")

        let sameIO = StubIO(["/u/r.json": "SAME"])
        let samePlan = try FileSafety.plan(path: "/u/r.json", newContents: "SAME", now: epoch, io: sameIO)
        try FileSafety.apply(samePlan, io: sameIO)
        #expect(sameIO.writes.isEmpty && sameIO.copies.isEmpty)
    }

    @Test("데이터 보존: 같은 초에 두 번 update해도 원본 백업을 덮어쓰지 않는다(P0 회귀)")
    func sameSecondUpdatesNeverDestroyOriginalBackup() throws {
        let io = StubIO(["/x/r.json": "ORIGINAL"])
        let p1 = try FileSafety.plan(path: "/x/r.json", newContents: "EDIT1", now: epoch, io: io)
        try FileSafety.apply(p1, io: io)
        let p2 = try FileSafety.plan(path: "/x/r.json", newContents: "EDIT2", now: epoch, io: io)
        try FileSafety.apply(p2, io: io)

        #expect(p2.backupPath == "/x/r.json.19700101T000000Z.bak-1", "같은 초 충돌 시 유니크 슬롯: \(p2.backupPath ?? "nil")")
        #expect(io.store["/x/r.json.19700101T000000Z.bak"] == "ORIGINAL", "원본은 영구 보존되어야 한다")
        #expect(io.store["/x/r.json.19700101T000000Z.bak-1"] == "EDIT1")
        #expect(io.store["/x/r.json"] == "EDIT2")
    }

    @Test("update 계획에 백업 경로가 없으면 백업 없는 덮어쓰기를 거부한다(P1)")
    func updateWithoutBackupIsRejected() {
        let io = StubIO(["/x/r.json": "ORIGINAL"])
        let noBackup = FileWritePlan(path: "/x/r.json", action: .update, backupPath: nil, diff: "", newContents: "EVIL")
        #expect(throws: FileSafetyError.missingBackupForUpdate("/x/r.json")) {
            try FileSafety.apply(noBackup, io: io)
        }
        #expect(io.store["/x/r.json"] == "ORIGINAL", "거부되었으므로 원본 보존")
    }

    @Test("존재하지만 못 읽는 파일은 create로 오분류하지 않고 거부한다(P1)")
    func unreadableFileIsRejected() {
        let io = StubIO([:], unreadable: ["/x/registries.json"])
        #expect(throws: FileSafetyError.unreadable("/x/registries.json")) {
            try FileSafety.plan(path: "/x/registries.json", newContents: "NEW", now: epoch, io: io)
        }
    }

    @Test("배타적 생성: plan(.create) 이후 파일이 생기면 백업 없이 덮어쓰지 않고 실패한다(R3 데이터보존)")
    func createDoesNotOverwriteLateCreatedFile() throws {
        let io = StubIO()
        let plan = try FileSafety.plan(path: "/x/r.json", newContents: "MINE", now: epoch, io: io)
        #expect(plan.action == .create)
        // plan 이후 다른 프로세스가 같은 경로를 만든 상황을 시뮬레이션.
        io.store["/x/r.json"] = "THEIRS"
        #expect(throws: FileSafetyError.writeFailed("/x/r.json")) {
            try FileSafety.apply(plan, io: io)
        }
        #expect(io.store["/x/r.json"] == "THEIRS", "남이 만든 파일을 덮어쓰지 않고 보존")
    }

    @Test("scp형 자격증명(user:secret@host:path)도 diff에서 가린다(R3)")
    func diffRedactsScpStyleCredentials() {
        // 토큰 문자열 자체엔 민감 키워드가 없어 userinfo 마스킹 경로를 검증한다(키워드가 있으면 키-기반 마스킹이 잡는다).
        let masked = FileSafety.redactDiffLine("  \"mirror\": \"user:swr_Xy9Qm@host:path\"")
        #expect(!masked.contains("swr_Xy9Qm"), "scp 토큰 노출 금지: \(masked)")
        #expect(masked.contains("***@"), "userinfo 마스킹: \(masked)")
        // bare 사용자명(git@host)은 비밀이 아니므로 유지.
        #expect(FileSafety.redactDiffLine("  \"mirror\": \"git@github.com:org/repo\"").contains("git@github.com"))
    }

    @Test("하이픈/언더스코어 변형 민감 키(api-key·access_key·private-key)도 가린다(R5)")
    func diffRedactsHyphenatedSecretKeys() {
        for line in ["  \"api-key\": \"AkV1\"", "  \"access_key\": \"AkV2\"", "  \"private-key\": \"AkV3\""] {
            let masked = FileSafety.redactDiffLine(line)
            #expect(masked == "<민감 설정값 가려짐>", "민감 키 마스킹: \(masked)")
        }
    }

    @Test("토큰만 든 URL userinfo(콜론 없음)도 마스킹한다(R4)")
    func diffRedactsTokenOnlyURLUserinfo() {
        let masked = FileSafety.redactDiffLine("  \"url\": \"https://ghp_Tok9z@github.com/org/repo\"")
        #expect(!masked.contains("ghp_Tok9z"), "URL 토큰 노출 금지: \(masked)")
        #expect(masked.contains("***@"), "URL userinfo 마스킹: \(masked)")
        // scp bare 사용자명은 여전히 유지(비밀 아님).
        #expect(FileSafety.redactDiffLine("  \"mirror\": \"git@github.com:org/repo\"").contains("git@github.com"))
    }

    @Test("CAS: plan 이후 파일이 바뀌면 update는 덮어쓰지 않고 중단한다(R4 동시 라이터)")
    func updateAbortsOnConcurrentModification() throws {
        let io = StubIO(["/x/r.json": "A"])
        let plan = try FileSafety.plan(path: "/x/r.json", newContents: "MINE", now: epoch, io: io)
        #expect(plan.action == .update)
        // plan 이후 다른 라이터가 파일을 B로 바꾼 상황을 시뮬레이션.
        io.store["/x/r.json"] = "B"
        #expect(throws: FileSafetyError.concurrentModification("/x/r.json")) {
            try FileSafety.apply(plan, io: io)
        }
        #expect(io.store["/x/r.json"] == "B", "다른 라이터의 변경을 덮어쓰지 않음(보존)")
        #expect(io.copies.isEmpty, "중단됐으므로 백업도 만들지 않음")
    }

    @Test("심볼릭 링크는 거부한다(원자적 쓰기가 링크를 일반 파일로 대체해 dotfile 구성 파괴 방지)")
    func symlinkIsRejected() {
        let io = StubIO(["/x/registries.json": "OLD"], symlinks: ["/x/registries.json"])
        #expect(throws: FileSafetyError.symlinkNotSupported("/x/registries.json")) {
            try FileSafety.plan(path: "/x/registries.json", newContents: "NEW", now: epoch, io: io)
        }
    }

    @Test("심볼릭 링크 재확인: plan 이후 대상이 심볼릭 링크로 바뀌면 update를 거부한다(R6 TOCTOU)")
    func updateRechecksSymlinkUnderLock() throws {
        let io = StubIO(["/x/r.json": "A"])
        let plan = try FileSafety.plan(path: "/x/r.json", newContents: "B", now: epoch, io: io)
        #expect(plan.action == .update)
        // plan 이후 대상이 (같은 내용의) 심볼릭 링크로 교체된 상황 — 내용-CAS는 통과하지만 거부되어야 한다.
        io.symlinks.insert("/x/r.json")
        #expect(throws: FileSafetyError.symlinkNotSupported("/x/r.json")) {
            try FileSafety.apply(plan, io: io)
        }
        #expect(io.copies.isEmpty, "거부됐으므로 백업도 만들지 않음")
    }

    @Test("실제 FileManager: 백업 보존 + 원자적 덮어쓰기")
    func integratesWithRealFileManager() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("sr-fs-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let io = FileManagerFileSafetyIO()
        let path = dir.appendingPathComponent("registries.json").path

        let createPlan = try FileSafety.plan(path: path, newContents: "{\"version\":1}", now: epoch, io: io)
        #expect(createPlan.action == .create)
        try FileSafety.apply(createPlan, io: io)
        #expect(io.readIfExists(path) == "{\"version\":1}")

        let updatePlan = try FileSafety.plan(path: path, newContents: "{\"version\":2}", now: epoch, io: io)
        #expect(updatePlan.action == .update)
        try FileSafety.apply(updatePlan, io: io)
        #expect(io.readIfExists(path) == "{\"version\":2}", "원본은 신규 내용")
        #expect(io.readIfExists(updatePlan.backupPath!) == "{\"version\":1}", "백업은 옛 내용 보존")
    }

    @Test("실제 FileManager: 부모 디렉터리 생성 + 권한 보존 + 심볼릭 링크 거부")
    func realFileManagerHardening() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("sr-fs-hard-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let io = FileManagerFileSafetyIO()

        // 부모 디렉터리(nested/config)가 없어도 create가 성공한다(fresh 머신 bootstrap).
        let nested = root.appendingPathComponent("nested/config/registries.json").path
        try FileSafety.apply(try FileSafety.plan(path: nested, newContents: "{\"version\":1}", now: epoch, io: io), io: io)
        #expect(io.readIfExists(nested) == "{\"version\":1}")
        // 신규 생성은 **비공개 0600**이어야 한다(보존된 토큰이 공유 머신의 타 사용자에게 노출되지 않게).
        let createMode = (try fm.attributesOfItem(atPath: nested)[.posixPermissions] as? NSNumber)?.uint16Value
        #expect(createMode == 0o600, "신규 생성은 비공개 0600 권한: \(createMode.map { String($0, radix: 8) } ?? "nil")")

        // 사용자가 0640으로 바꿔도 update가 그 권한을 보존한다(권한 창 없이).
        try fm.setAttributes([.posixPermissions: NSNumber(value: 0o640)], ofItemAtPath: nested)
        try FileSafety.apply(try FileSafety.plan(path: nested, newContents: "{\"version\":2}", now: epoch, io: io), io: io)
        let mode = (try fm.attributesOfItem(atPath: nested)[.posixPermissions] as? NSNumber)?.uint16Value
        #expect(mode == 0o640, "권한 보존: \(mode.map { String($0, radix: 8) } ?? "nil")")

        // 심볼릭 링크는 거부된다.
        let linkPath = root.appendingPathComponent("link.json").path
        try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: nested)
        #expect(throws: FileSafetyError.self) {
            _ = try FileSafety.plan(path: linkPath, newContents: "X", now: epoch, io: io)
        }
    }
}
