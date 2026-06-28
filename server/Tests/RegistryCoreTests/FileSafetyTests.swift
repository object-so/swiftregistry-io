import Foundation
import Testing
@testable import RegistryCore

/// 파일 안전 쓰기 primitives(#58) — stub IO로 plan/apply/dry-run/diff/데이터보존을 결정적 검증 + 실제 FileManager 통합.
@Suite("파일 안전 쓰기")
struct FileSafetyTests {
    /// 테스트용 인메모리 IO. 실제 IO처럼 **백업은 기존 파일을 덮어쓰지 않는다**(copy가 충돌 시 throw). 단일 스레드 전용.
    private final class StubIO: FileSafetyIO, @unchecked Sendable {
        var store: [String: String]
        var writes: [(path: String, contents: String)] = []
        var copies: [(from: String, to: String)] = []
        init(_ store: [String: String] = [:]) { self.store = store }
        func readIfExists(_ path: String) -> String? { store[path] }
        func exists(_ path: String) -> Bool { store[path] != nil }
        func writeAtomically(_ contents: String, to path: String) throws { writes.append((path, contents)); store[path] = contents }
        func copy(from source: String, to destination: String) throws {
            guard store[destination] == nil else { throw FileSafetyError.backupWouldOverwrite(destination) }
            copies.append((source, destination)); store[destination] = store[source]
        }
    }

    private let epoch = Date(timeIntervalSince1970: 0)   // 1970-01-01T00:00:00Z → 결정적 백업 경로

    @Test("대상이 없으면 create(백업 없음), 동일하면 unchanged, 다르면 update(타임스탬프 백업)")
    func planClassifiesActions() {
        let create = FileSafety.plan(path: "/c/registries.json", newContents: "{\"v\":1}", now: epoch, io: StubIO())
        #expect(create.action == .create)
        #expect(create.backupPath == nil)

        let same = "{\"version\":1}"
        let unchanged = FileSafety.plan(path: "/u/registries.json", newContents: same, now: epoch, io: StubIO(["/u/registries.json": same]))
        #expect(unchanged.action == .unchanged)
        #expect(unchanged.backupPath == nil)
        #expect(unchanged.diff.isEmpty)

        let update = FileSafety.plan(path: "/x/registries.json", newContents: "{\"version\":2}", now: epoch, io: StubIO(["/x/registries.json": "{\"version\":1}"]))
        #expect(update.action == .update)
        #expect(update.backupPath == "/x/registries.json.19700101T000000Z.bak", "결정적 타임스탬프 백업 경로: \(update.backupPath ?? "nil")")
    }

    @Test("diff가 추가/제거 라인을 정확히 표시한다")
    func diffShowsAddedAndRemovedLines() {
        let plan = FileSafety.plan(path: "/x", newContents: "a\nB\nc\nd", now: epoch, io: StubIO(["/x": "a\nb\nc"]))
        #expect(plan.diff.contains("- b"), "제거 라인: \(plan.diff)")
        #expect(plan.diff.contains("+ B"), "추가 라인: \(plan.diff)")
        #expect(plan.diff.contains("+ d"), "추가 라인: \(plan.diff)")
        #expect(!plan.diff.contains("a"), "변경 없는 라인은 diff에 없어야: \(plan.diff)")
    }

    @Test("dry-run: plan만 계산하면 디스크(IO)가 전혀 변경되지 않는다")
    func dryRunDoesNotTouchDisk() {
        let io = StubIO(["/x/registries.json": "{\"version\":1}"])
        _ = FileSafety.plan(path: "/x/registries.json", newContents: "{\"version\":2}", now: epoch, io: io)
        #expect(io.writes.isEmpty, "dry-run은 쓰지 않아야")
        #expect(io.copies.isEmpty, "dry-run은 백업도 만들지 않아야")
        #expect(io.store["/x/registries.json"] == "{\"version\":1}", "원본 보존")
    }

    @Test("apply: create는 백업 없이 쓰고, update는 백업 복사 후 쓰고, unchanged는 no-op")
    func applyPerformsBackupAndAtomicWrite() throws {
        let createIO = StubIO()
        let createPlan = FileSafety.plan(path: "/c/r.json", newContents: "NEW", now: epoch, io: createIO)
        try FileSafety.apply(createPlan, io: createIO)
        #expect(createIO.copies.isEmpty)
        #expect(createIO.store["/c/r.json"] == "NEW")

        let updateIO = StubIO(["/x/r.json": "OLD"])
        let updatePlan = FileSafety.plan(path: "/x/r.json", newContents: "NEW", now: epoch, io: updateIO)
        try FileSafety.apply(updatePlan, io: updateIO)
        #expect(updateIO.copies.first?.to == updatePlan.backupPath)
        #expect(updateIO.store[updatePlan.backupPath!] == "OLD", "백업은 원본 내용 보존")
        #expect(updateIO.store["/x/r.json"] == "NEW", "원본 경로는 신규 내용")

        let sameIO = StubIO(["/u/r.json": "SAME"])
        let samePlan = FileSafety.plan(path: "/u/r.json", newContents: "SAME", now: epoch, io: sameIO)
        try FileSafety.apply(samePlan, io: sameIO)
        #expect(sameIO.writes.isEmpty && sameIO.copies.isEmpty)
    }

    @Test("데이터 보존: 같은 초에 두 번 update해도 원본 백업을 덮어쓰지 않는다(P0 회귀)")
    func sameSecondUpdatesNeverDestroyOriginalBackup() throws {
        let io = StubIO(["/x/r.json": "ORIGINAL"])
        // 1차 갱신(now=epoch) — 원본을 <ts>.bak로 보존.
        let p1 = FileSafety.plan(path: "/x/r.json", newContents: "EDIT1", now: epoch, io: io)
        try FileSafety.apply(p1, io: io)
        // 2차 갱신(같은 epoch 초) — 백업 경로 충돌 시 유니크 슬롯(-1)을 잡아야 원본 백업이 보존된다.
        let p2 = FileSafety.plan(path: "/x/r.json", newContents: "EDIT2", now: epoch, io: io)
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

    @Test("실제 FileManager로 백업 보존 + 원자적 덮어쓰기를 검증한다")
    func integratesWithRealFileManager() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("sr-fs-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let io = FileManagerFileSafetyIO()
        let path = dir.appendingPathComponent("registries.json").path

        let createPlan = FileSafety.plan(path: path, newContents: "{\"version\":1}", now: epoch, io: io)
        #expect(createPlan.action == .create)
        try FileSafety.apply(createPlan, io: io)
        #expect(io.readIfExists(path) == "{\"version\":1}")

        let updatePlan = FileSafety.plan(path: path, newContents: "{\"version\":2}", now: epoch, io: io)
        #expect(updatePlan.action == .update)
        try FileSafety.apply(updatePlan, io: io)
        #expect(io.readIfExists(path) == "{\"version\":2}", "원본은 신규 내용")
        #expect(io.readIfExists(updatePlan.backupPath!) == "{\"version\":1}", "백업은 옛 내용 보존")
    }
}
