import Foundation
import XCTest
@testable import RegistryCore

final class JFrogSetupTests: XCTestCase {
    /// 읽을 때마다 내용을 바꿀 수 있는 메모리 I/O. `readBytesIfExists`(병합용 읽기) 뒤에 다른 프로세스가 파일을
    /// 고친 상황을 `afterBytesRead` 로 재현한다.
    private final class StubIO: FileSafetyIO, @unchecked Sendable {
        var store: [String: String]
        var afterBytesRead: ((StubIO) -> Void)?
        init(_ store: [String: String] = [:]) { self.store = store }
        func readIfExists(_ path: String) -> String? { store[path] }
        func readBytesIfExists(_ path: String) -> Data? {
            let bytes = store[path].map { Data($0.utf8) }
            afterBytesRead?(self); afterBytesRead = nil
            return bytes
        }
        func exists(_ path: String) -> Bool { store[path] != nil }
        func isFile(_ path: String) -> Bool { store[path] != nil }
        func isSymlink(_ path: String) -> Bool { false }
        var failWritesTo: Set<String> = []
        var failRemoves = false
        func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws {
            if failWritesTo.contains(path) { throw FileSafetyError.writeFailed(path) }
            noteMutation(path)
            store[path] = contents
        }
        func remove(_ path: String) throws {
            if failRemoves { throw FileSafetyError.writeFailed(path) }
            noteMutation(path)
            store[path] = nil
        }
        func copy(from source: String, to destination: String) throws { store[destination] = store[source] }
        /// 잠금을 잡은 경로의 기록과, 잠금 **밖**에서 일어난 되돌리기 쓰기·삭제(있으면 안 된다).
        var locked: [String] = []
        private var holding: Set<String> = []
        var unlockedRollbackWrites: [String] = []
        var trackUnlocked = false
        func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T {
            locked.append(path); holding.insert(path)
            defer { holding.remove(path) }
            return try body()
        }
        func noteMutation(_ path: String) { if trackUnlocked, !holding.contains(path) { unlockedRollbackWrites.append(path) } }
    }

    private let directory = "/project/.swiftpm/configuration"
    private var registriesPath: String { directory + "/registries.json" }
    private let epoch = Date(timeIntervalSince1970: 0)

    private func plan(_ io: StubIO) throws -> [FileWritePlan] {
        let connection = try JFrogConfigGenerator.Connection(
            baseURL: "https://acme.jfrog.io/artifactory/api/swift/swift-virtual", authReference: .environmentVariable("T"))
        return try JFrogSetup.plan(connection: connection, scopes: ["acme"], mirrors: [],
                                   configurationDirectory: directory, now: epoch, io: io)
    }

    func testMergesIntoLoadableExistingFile() throws {
        let io = StubIO([registriesPath: #"{"version":1,"registries":{"other":{"url":"https://other.example.com"}}}"#])
        let plans = try plan(io)
        XCTAssertEqual(plans.map(\.action), [.update])
        XCTAssertTrue(plans[0].newContents.contains("other.example.com"))
        XCTAssertTrue(plans[0].newContents.contains("acme.jfrog.io"))
    }

    func testAcceptsVersionWrittenAsFloat() throws {
        // SwiftPM 은 1.0 도 버전 1 로 읽는다 — 표기가 다르다고 멀쩡한 설정을 거부하지 않는다.
        let io = StubIO([registriesPath: #"{"version":1.0,"registries":{"other":{"url":"https://other.example.com"}}}"#])
        XCTAssertEqual(try plan(io).map(\.action), [.update])
    }

    func testRegistryOnlyUpdateIgnoresBrokenMirrorsFile() throws {
        // registries.json 만 갱신하는 작업은, 읽지도 고치지도 않을 mirrors.json 이 깨져 있어도 막히지 않는다.
        let io = StubIO([registriesPath: #"{"version":1,"registries":{"other":{"url":"https://other.example.com"}}}"#,
                         directory + "/mirrors.json": "{ not json"])
        XCTAssertEqual(try plan(io).map(\.action), [.update])
        // 미러를 함께 다룰 때는 깨진 mirrors.json 을 거부한다.
        XCTAssertThrowsError(try bothPlans(io))
    }

    func testCreatesWhenMissing() throws {
        XCTAssertEqual(try plan(StubIO()).map(\.action), [.create])
    }

    func testRejectsExistingFileSwiftPMCannotLoad() {
        // JSON 으로는 유효하지만 SwiftPM 이 읽지 못하는 형태 — 병합해도 여전히 읽히지 않으므로 손대지 않는다.
        for contents in [
            #"{"version":2,"registries":{}}"#,
            #"{"registries":{"acme":{"url":"https://x.example.com"}}}"#,
            #"{"version":1,"registries":{"other":{"uri":"https://other.example.com"}}}"#,
            #"{"version":1,"registries":{"other":"https://other.example.com"}}"#,
            #"{"version":1,"registries":[],"authentication":{}}"#,
            #"{"version":1,"registries":{},"authentication":{"h.example.com":{"type":"magic"}}}"#,
            #"{"version":1,"registries":{},"authentication":{"h.example.com":{}}}"#,
            #"{"version":1,"registries":{"other":{"url":"https://other.example.com","supportsAvailability":"yes"}}}"#,
            #"{"version":1,"registries":{},"authentication":{"h.example.com":{"type":"token","loginAPIPath":7}}}"#,
        ] {
            let io = StubIO([registriesPath: contents])
            XCTAssertThrowsError(try plan(io), contents)
            XCTAssertEqual(io.store[registriesPath], contents, "거부한 파일은 그대로여야 한다")
        }
    }

    func testDetectsEditBetweenMergeReadAndPlan() {
        // 병합용으로 읽은 직후 다른 프로세스가 파일을 고친다. 계획이 그 새 내용을 기준으로 삼으면 적용 단계의
        // 비교가 통과해 그 편집을 덮어쓴다 — 계획 단계에서 잡아야 한다.
        let original = #"{"version":1,"registries":{"other":{"url":"https://other.example.com"}}}"#
        let edited = #"{"version":1,"registries":{"other":{"url":"https://other.example.com"},"added":{"url":"https://added.example.com"}}}"#
        let io = StubIO([registriesPath: original])
        io.afterBytesRead = { $0.store[self.registriesPath] = edited }
        XCTAssertThrowsError(try plan(io)) { error in
            XCTAssertEqual(error as? FileSafetyError, .concurrentModification(self.registriesPath))
        }
        XCTAssertEqual(io.store[registriesPath], edited, "다른 프로세스의 편집은 그대로 남아야 한다")

        // 병합용 읽기 뒤에 파일이 새로 생긴 경우도 같다.
        let created = StubIO()
        created.afterBytesRead = { $0.store[self.registriesPath] = original }
        XCTAssertThrowsError(try plan(created))
        // 병합용 읽기 뒤에 파일이 사라진 경우.
        let removed = StubIO([registriesPath: original])
        removed.afterBytesRead = { $0.store[self.registriesPath] = nil }
        XCTAssertThrowsError(try plan(removed))
    }

    // MARK: - 두 파일을 함께 적용

    private var mirrorsPath: String { directory + "/mirrors.json" }
    private func bothPlans(_ io: StubIO) throws -> [FileWritePlan] {
        let connection = try JFrogConfigGenerator.Connection(
            baseURL: "https://acme.jfrog.io/artifactory/api/swift/swift-virtual", authReference: .environmentVariable("T"))
        return try JFrogSetup.plan(connection: connection, scopes: ["acme"],
                                   mirrors: [.init(original: "https://github.com/acme/pkg", mirror: "https://mirror.example.com/pkg")],
                                   configurationDirectory: directory, now: epoch, io: io)
    }

    func testApplyAllRollsBackUpdateWhenSecondFails() throws {
        let original = #"{"version":1,"registries":{"other":{"url":"https://other.example.com"}}}"#
        let io = StubIO([registriesPath: original])
        let plans = try bothPlans(io)
        XCTAssertEqual(plans.map(\.action), [.update, .create])
        io.failWritesTo = [mirrorsPath]
        XCTAssertThrowsError(try FileSafety.applyAll(plans, io: io)) { XCTAssertEqual($0 as? FileSafetyError, .writeFailed(self.mirrorsPath)) }
        XCTAssertEqual(io.store[registriesPath], original, "첫 파일은 원래 내용으로 돌아와야 한다")
        XCTAssertNil(io.store[mirrorsPath])
    }

    func testApplyAllRemovesCreatedFileWhenSecondFails() throws {
        let io = StubIO()
        let plans = try bothPlans(io)
        XCTAssertEqual(plans.map(\.action), [.create, .create])
        io.failWritesTo = [mirrorsPath]
        XCTAssertThrowsError(try FileSafety.applyAll(plans, io: io))
        XCTAssertNil(io.store[registriesPath], "이번 실행이 만든 파일은 지워져야 한다")
    }

    func testApplyAllReportsWhatCouldNotBeRolledBack() throws {
        let io = StubIO()
        let plans = try bothPlans(io)
        io.failWritesTo = [mirrorsPath]
        io.failRemoves = true
        XCTAssertThrowsError(try FileSafety.applyAll(plans, io: io)) {
            XCTAssertEqual($0 as? FileSafetyError, .partiallyApplied([self.registriesPath]))
        }
    }

    func testApplyAllAppliesBothOnSuccess() throws {
        let io = StubIO()
        try FileSafety.applyAll(try bothPlans(io), io: io)
        XCTAssertNotNil(io.store[registriesPath])
        XCTAssertNotNil(io.store[mirrorsPath])
    }

    func testRollbackRunsUnderTheFileLock() throws {
        // 되돌리기의 확인과 쓰기·삭제는 그 파일의 잠금 안에서 일어나야 한다(확인과 쓰기 사이에 다른 라이터가 끼어들지 못하게).
        for seed in [[registriesPath: #"{"version":1,"registries":{"other":{"url":"https://other.example.com"}}}"#], [:]] {
            let io = StubIO(seed)
            let plans = try bothPlans(io)
            io.failWritesTo = [mirrorsPath]
            io.locked = []
            XCTAssertThrowsError(try FileSafety.applyAll(plans, io: io))
            XCTAssertEqual(io.locked.last, registriesPath, "되돌리기가 잠금을 잡지 않았다")
        }
        // 되돌리는 변경이 잠금 밖에서 일어나지 않는다(적용 단계의 create 는 배타적 생성이라 잠금이 없다 — 되돌리기만 본다).
        let io = StubIO()
        let plans = try bothPlans(io)
        io.failWritesTo = [mirrorsPath]
        try FileSafety.apply(plans[0], io: io)
        io.trackUnlocked = true
        XCTAssertThrowsError(try FileSafety.applyAll([plans[1]], io: io))
        XCTAssertEqual(io.unlockedRollbackWrites, [])
    }

    func testRollbackLeavesFileChangedByAnotherWriter() throws {
        // 우리가 쓴 뒤 다른 라이터가 고친 파일은 되돌리지 않고, 되돌리지 못한 것으로 보고한다.
        let io = StubIO()
        let plans = try bothPlans(io)
        io.failWritesTo = [mirrorsPath]
        let other = #"{"version":1,"registries":{"theirs":{"url":"https://theirs.example.com"}}}"#
        // 첫 파일이 쓰인 직후(둘째가 실패하기 전)에 다른 라이터가 첫 파일을 바꾼다.
        try FileSafety.apply(plans[0], io: io)
        io.store[registriesPath] = other
        XCTAssertThrowsError(try FileSafety.applyAll([plans[1]], io: io))
        XCTAssertEqual(io.store[registriesPath], other)
    }
}
