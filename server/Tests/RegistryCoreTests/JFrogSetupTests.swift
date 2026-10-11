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
        func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws { store[path] = contents }
        func copy(from source: String, to destination: String) throws { store[destination] = store[source] }
        func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T { try body() }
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
}
