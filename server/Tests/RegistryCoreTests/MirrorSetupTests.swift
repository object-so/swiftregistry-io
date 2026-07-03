import Foundation
import Testing
@testable import RegistryCore

/// (#75) `swiftregistry mirror` 명령군이 쓰는 mirrors.json 계획 로직 — do-no-harm upsert·백업·자격증명 거부를 검증한다.
@Suite("mirror setup(#75)")
struct MirrorSetupTests {
    static let now = Date(timeIntervalSince1970: 0)

    @Test("add: 파일 없으면 original→mirror 매핑으로 생성한다")
    func addCreates() throws {
        let io = MemIO()
        let path = "/proj/.swiftpm/configuration/mirrors.json"
        let plan = try MirrorSetup.runAdd(original: "https://github.com/apple/swift-nio",
                                          mirror: "https://registry.test/apple/swift-nio", path: path, now: Self.now, io: io)
        #expect(plan.action == .create)
        let written = try MirrorsConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.mappings.count == 1)
        #expect(written.mappings.first?.original == "https://github.com/apple/swift-nio")
        #expect(written.mappings.first?.mirror == "https://registry.test/apple/swift-nio")
    }

    @Test("add: 기존 다른 매핑·미지 키를 보존하며 upsert하고 백업을 만든다")
    func addPreservesExisting() throws {
        let io = MemIO()
        let path = "/cfg/mirrors.json"
        io.files[path] = #"{"object":[{"original":"https://github.com/other/lib","mirror":"https://registry.test/other/lib","note":"keep"}],"version":1}"#
        let plan = try MirrorSetup.runAdd(original: "https://github.com/apple/swift-nio",
                                          mirror: "https://registry.test/apple/swift-nio", path: path, now: Self.now, io: io)
        #expect(plan.action == .update)
        #expect(plan.backupPath != nil, "update는 원본 백업 생성")
        let written = try MirrorsConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.mappings.count == 2)
        let other = written.root["object"]?.arrayValue?.first { $0["original"]?.stringValue == "https://github.com/other/lib" }
        #expect(other?["note"]?.stringValue == "keep", "다른 매핑의 미지 키 보존")
    }

    @Test("add: 같은 original이면 mirror만 갱신(멱등 upsert, 중복 없음)")
    func addUpsertsSameOriginal() throws {
        let io = MemIO()
        let path = "/cfg/mirrors.json"
        _ = try MirrorSetup.runAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b", path: path, now: Self.now, io: io)
        _ = try MirrorSetup.runAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b2", path: path, now: Self.now, io: io)
        let written = try MirrorsConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.mappings.count == 1)
        #expect(written.mappings.first?.mirror == "https://registry.test/a/b2")
    }

    @Test("add: 자격증명(userinfo)이 있는 엔드포인트는 거부한다(토큰 미유출)")
    func addRejectsCredentials() throws {
        let io = MemIO()
        let path = "/cfg/mirrors.json"
        #expect(throws: (any Error).self) {
            try MirrorSetup.runAdd(original: "https://tok@github.com/a/b", mirror: "https://registry.test/a/b", path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == nil, "거부 시 파일 미생성")
    }

    @Test("add: 기존 파일이 JSON 객체가 아니면 거부·덮어쓰지 않는다(do-no-harm)")
    func addRefusesMalformed() throws {
        let io = MemIO()
        let path = "/cfg/mirrors.json"
        io.files[path] = "not json {{"
        #expect(throws: (any Error).self) {
            try MirrorSetup.runAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b", path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == "not json {{", "원본 미변경")
    }

    @Test("doctor: 원본 바이트가 유효 UTF-8이 아니면 invalidJSON으로 보고한다(손실 디코딩 false-green 방지)")
    func doctorRejectsInvalidUTF8() throws {
        // 실제 FS 경로: 잘못된 UTF-8 바이트(0xFF)를 담은 파일. MemIO는 String 기반이라 이 경로를 재현 못 하므로
        // FileManagerFileSafetyIO로 원본 바이트를 읽어 검증한다.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mirror-utf8-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("mirrors.json")
        // `{"object":[],"version":1}` 형태지만 값에 잘못된 바이트를 섞는다.
        var bytes = Array(#"{"object":[],"version":1,"x":"#.utf8)
        bytes += [0x22, 0xFF, 0x22, 0x7D]   // "  0xFF  "  }
        try Data(bytes).write(to: file)
        let report = MirrorSetup.doctor(path: file.path, io: FileManagerFileSafetyIO())
        #expect(report.status == .invalidJSON, "잘못된 UTF-8은 SwiftPM이 거부 → doctor도 불건강")
        #expect(!report.isHealthy)
    }

    @Test("defaultPath는 프로젝트 루트의 .swiftpm/configuration/mirrors.json")
    func defaultPath() {
        #expect(MirrorSetup.defaultPath(projectRoot: "/proj") == "/proj/.swiftpm/configuration/mirrors.json")
        #expect(MirrorSetup.defaultPath(projectRoot: "/proj/") == "/proj/.swiftpm/configuration/mirrors.json", "후행 슬래시 정규화")
    }

    // MARK: - import

    @Test("import: 소스 매핑을 대상으로 병합하며 대상의 다른 매핑을 보존한다")
    func importMerges() throws {
        let io = MemIO()
        let path = "/proj/.swiftpm/configuration/mirrors.json"
        io.files[path] = #"{"object":[{"original":"https://github.com/keep/lib","mirror":"https://registry.test/keep/lib"}],"version":1}"#
        let source = #"{"object":[{"original":"https://github.com/apple/swift-nio","mirror":"https://registry.test/apple/swift-nio"}],"version":1}"#
        let plan = try MirrorSetup.planImport(fromContents: source, path: path, now: Self.now, io: io)
        try FileSafety.apply(plan, io: io)
        let written = try MirrorsConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.mappings.count == 2, "기존 매핑 보존 + 소스 매핑 추가")
        #expect(written.mappings.contains { $0.original == "https://github.com/keep/lib" })
        #expect(written.mappings.contains { $0.original == "https://github.com/apple/swift-nio" })
    }

    @Test("import: 대상 없으면 소스 매핑으로 생성한다")
    func importCreates() throws {
        let io = MemIO()
        let path = "/proj/.swiftpm/configuration/mirrors.json"
        let source = #"{"object":[{"original":"https://github.com/a/b","mirror":"https://registry.test/a/b"}],"version":1}"#
        let plan = try MirrorSetup.planImport(fromContents: source, path: path, now: Self.now, io: io)
        #expect(plan.action == .create)
        try FileSafety.apply(plan, io: io)
        let written = try MirrorsConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.mappings.count == 1)
    }

    @Test("import: 소스에 자격증명이 있으면 거부하고 대상을 덮어쓰지 않는다")
    func importRejectsCredentials() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[],"version":1}"#
        let source = #"{"object":[{"original":"https://tok@github.com/a/b","mirror":"https://registry.test/a/b"}],"version":1}"#
        #expect(throws: (any Error).self) {
            try MirrorSetup.planImport(fromContents: source, path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == #"{"object":[],"version":1}"#, "대상 미변경")
    }

    // MARK: - doctor

    @Test("doctor: 파일 없으면 missing(건강 — 미설정)")
    func doctorMissing() {
        let io = MemIO()
        let report = MirrorSetup.doctor(path: "/proj/mirrors.json", io: io)
        #expect(report.status == .missing)
        #expect(report.isHealthy)
        #expect(report.mappingCount == 0)
    }

    @Test("doctor: 유효한 매핑은 ok")
    func doctorOK() {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[{"original":"https://github.com/a/b","mirror":"https://registry.test/a/b"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .ok)
        #expect(report.isHealthy)
        #expect(report.mappingCount == 1)
        #expect(report.issues.isEmpty)
    }

    @Test("doctor: JSON 객체가 아니면 invalidJSON(불건강)")
    func doctorInvalidJSON() {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = "not json {{"
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .invalidJSON)
        #expect(!report.isHealthy)
    }

    @Test("doctor: original만 있고 mirror 문자열이 없는 불량 항목을 문제로 보고한다(false-green 방지)")
    func doctorFlagsMalformedEntry() {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        // 수동 편집/부분 쓰기로 mirror 키가 빠진 항목 — JSON 객체로는 파싱되나 SwiftPM은 거부한다.
        io.files[path] = #"{"object":[{"original":"https://github.com/a/b"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .hasIssues, "형식 불량 항목은 ok가 아님(게이트가 false-green 내지 않음)")
        #expect(!report.isHealthy)
        #expect(report.issues.contains { $0.contains("형식 불량") })
    }

    @Test("import: 소스의 형식 불량 항목 수를 droppedEntryCount로 노출한다(조용한 누락 방지)")
    func importReportsDroppedEntries() {
        // 유효 1건 + mirror 누락 1건 → 드롭 1건.
        let source = #"{"object":[{"original":"https://github.com/a/b","mirror":"https://registry.test/a/b"},{"original":"https://github.com/c/d"}],"version":1}"#
        #expect(MirrorSetup.droppedEntryCount(inSource: source) == 1)
        // 전부 유효면 0.
        let clean = #"{"object":[{"original":"https://github.com/a/b","mirror":"https://registry.test/a/b"}],"version":1}"#
        #expect(MirrorSetup.droppedEntryCount(inSource: clean) == 0)
        // 파싱 불가면 0(planImport가 throw로 처리하므로 여기선 집계만 안전하게).
        #expect(MirrorSetup.droppedEntryCount(inSource: "not json {{") == 0)
    }

    @Test("doctor: object가 배열이 아니거나 version이 없으면 SwiftPM 스키마 위반으로 보고한다(false-green 방지)")
    func doctorFlagsSchemaViolations() {
        let io = MemIO()
        // object가 딕셔너리(비-배열) → SwiftPM typeMismatch.
        io.files["/a/mirrors.json"] = #"{"object":{},"version":1}"#
        let r1 = MirrorSetup.doctor(path: "/a/mirrors.json", io: io)
        #expect(r1.status == .hasIssues); #expect(!r1.isHealthy)
        #expect(r1.issues.contains { $0.contains("object") })
        // version 누락 → SwiftPM keyNotFound.
        io.files["/b/mirrors.json"] = #"{"object":[]}"#
        let r2 = MirrorSetup.doctor(path: "/b/mirrors.json", io: io)
        #expect(r2.status == .hasIssues); #expect(!r2.isHealthy)
        #expect(r2.issues.contains { $0.contains("version") })
    }

    @Test("import: JSON 객체지만 SwiftPM 스키마가 아닌 소스는 거부한다(조용한 성공 방지)")
    func importRejectsNonSchemaSource() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[],"version":1}"#
        // object가 배열이 아닌 소스.
        #expect(throws: (any Error).self) {
            try MirrorSetup.planImport(fromContents: #"{"object":{},"version":1}"#, path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == #"{"object":[],"version":1}"#, "대상 미변경")
    }

    @Test("import: 소스의 중복 original은 first-wins로 병합한다(SwiftPM 의미 보존)")
    func importDuplicateFirstWins() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        let source = #"{"object":[{"original":"https://github.com/a/b","mirror":"https://registry.test/first"},{"original":"https://github.com/a/b","mirror":"https://registry.test/second"}],"version":1}"#
        let plan = try MirrorSetup.planImport(fromContents: source, path: path, now: Self.now, io: io)
        try FileSafety.apply(plan, io: io)
        let written = try MirrorsConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.mappings.count == 1)
        #expect(written.mappings.first?.mirror == "https://registry.test/first", "첫 항목이 이긴다")
    }

    @Test("resolveProjectRoot: 하위 디렉터리에서 Package.swift가 있는 루트를 상향 탐색한다")
    func resolveProjectRootWalksUp() {
        let io = MemIO()
        io.files["/proj/Package.swift"] = "// swift-tools-version:6.1"
        // 하위 디렉터리에서 실행 → 루트 /proj 를 찾는다.
        #expect(MirrorSetup.resolveProjectRoot(from: "/proj/Sources/App", io: io) == "/proj")
        // 루트 자체.
        #expect(MirrorSetup.resolveProjectRoot(from: "/proj", io: io) == "/proj")
        // Package.swift 없으면 nil(못 찾음 — 호출부가 오류 처리).
        #expect(MirrorSetup.resolveProjectRoot(from: "/other/dir", io: io) == nil)
    }

    @Test("doctor: scheme-less query/fragment(github.com/a/b?token=)는 bare 경로로 통과하지 않는다(토큰 벡터 차단)")
    func doctorRejectsQueryOnBarePath() {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[{"original":"github.com/org/repo?access_token=SECRET","mirror":"vendor/lib"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .hasIssues, "query string은 토큰 벡터 — bare 경로 허용으로 우회 불가")
        #expect(!report.isHealthy)
        #expect(!report.issues.contains { $0.contains("SECRET") }, "값 미노출")
    }

    @Test("doctor/add: scheme 오형(https:/host) URL은 bare 경로로 통과하지 않는다(false-green 방지)")
    func rejectsMalformedSchemeURL() throws {
        // single-slash 오형 URL — 정상 https:// 의존성과 매칭 안 됨.
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[{"original":"https:/github.com/apple/swift-nio","mirror":"vendor/lib"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .hasIssues, "scheme 오형은 URL 검증 경로에서 거부")
        #expect(!report.isHealthy)
        // add 입력으로도 거부.
        let io2 = MemIO()
        #expect(throws: (any Error).self) {
            try MirrorSetup.runAdd(original: "https:/github.com/a/b", mirror: "vendor/lib", path: "/p2/mirrors.json", now: Self.now, io: io2)
        }
    }

    @Test("doctor/add: 콜론 없는 scheme 오타(https//host)는 bare 경로로 통과하지 않는다")
    func rejectsColonlessSchemeURL() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[{"original":"https//github.com/apple/swift-nio","mirror":"vendor/lib"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .hasIssues, "콜론 없는 scheme(//) 오타는 거부")
        #expect(!report.isHealthy)
        // 정상 bare 경로/식별자는 계속 허용(회귀 방지).
        let io2 = MemIO()
        io2.files[path] = #"{"object":[{"original":"apple/swift-nio","mirror":"vendor/lib"}],"version":1}"#
        #expect(MirrorSetup.doctor(path: path, io: io2).isHealthy)
    }

    @Test("add: 대상이 symlink면 링크 대상을 읽기 전에 거부한다")
    func addRejectsSymlinkTargetBeforeReading() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mirror-symlink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"{"object":[],"version":1}"#.utf8).write(to: dir.appendingPathComponent("real.json"))
        let link = dir.appendingPathComponent("mirrors.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appendingPathComponent("real.json"))
        let io = FileManagerFileSafetyIO()
        #expect(throws: FileSafetyError.self) {
            try MirrorSetup.planAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b", path: link.path, now: Self.now, io: io)
        }
    }

    @Test("resolveProjectRoot: 디렉터리명 Package.swift는 패키지 루트로 오인하지 않는다(정규 파일만)")
    func resolveProjectRootRequiresRegularFile() throws {
        // 실제 FS: `Package.swift`라는 이름의 디렉터리 — ProjectDetector와 동일하게 정규 파일이 아니면 루트 아님.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mirror-pkgdir-\(UUID().uuidString)")
        let sub = root.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Package.swift"), withIntermediateDirectories: true)  // 디렉터리!
        defer { try? FileManager.default.removeItem(at: root) }
        let io = FileManagerFileSafetyIO()
        #expect(MirrorSetup.resolveProjectRoot(from: sub.path, io: io) == nil, "디렉터리 Package.swift는 루트가 아님")
        // 정규 파일이면 루트로 인정.
        try Data("// pkg".utf8).write(to: sub.appendingPathComponent("Package.swift"))
        #expect(MirrorSetup.resolveProjectRoot(from: sub.path, io: io) == sub.path)
    }

    @Test("resolveProjectRoot: '.'·'..' 경로에서 크래시하지 않고 nil을 반환한다(Linux deletingLastPathComponent trap 회피)")
    func resolveProjectRootDotPaths() {
        let io = MemIO()   // Package.swift 없음
        #expect(MirrorSetup.resolveProjectRoot(from: ".", io: io) == nil)
        #expect(MirrorSetup.resolveProjectRoot(from: "..", io: io) == nil)
        #expect(MirrorSetup.resolveProjectRoot(from: "./", io: io) == nil)
        // '.'에서 cwd Package.swift가 있으면 "." 반환.
        let io2 = MemIO(); io2.files["Package.swift"] = "// pkg"
        #expect(MirrorSetup.resolveProjectRoot(from: ".", io: io2) == ".")
    }

    @Test("resolveProjectRoot: 상대 경로도 cwd까지 탐색한다(중첩 .swiftpm 방지)")
    func resolveProjectRootRelative() {
        let io = MemIO()
        io.files["Package.swift"] = "// swift-tools-version:6.1"   // cwd의 Package.swift(상대)
        #expect(MirrorSetup.resolveProjectRoot(from: "Sources/App", io: io) == ".", "상대 경로가 소진되면 cwd 확인")
        // cwd에도 없으면 nil.
        let io2 = MemIO()
        #expect(MirrorSetup.resolveProjectRoot(from: "Sources/App", io: io2) == nil)
    }

    @Test("import: 유효 매핑이 없는 소스는 대상을 새로 만들지 않는다(no-op)")
    func importEmptySourceIsNoOp() throws {
        let io = MemIO()
        let path = "/proj/.swiftpm/configuration/mirrors.json"   // 대상 없음
        let plan = try MirrorSetup.planImport(fromContents: #"{"object":[],"version":1}"#, path: path, now: Self.now, io: io)
        #expect(plan.action == .unchanged, "빈 import는 no-op")
        try FileSafety.apply(plan, io: io)
        #expect(io.files[path] == nil, "빈 mirrors.json을 생성하지 않음")
    }

    @Test("add/import: 기존 대상이 SwiftPM 스키마 위반이면 거부한다(성공 오보 방지)")
    func writeRejectsMalformedTarget() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        // object는 배열이나 version이 문자열 → SwiftPM/doctor가 거부하는 형태.
        io.files[path] = #"{"object":[],"version":"1"}"#
        #expect(throws: (any Error).self) {
            try MirrorSetup.planAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b", path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == #"{"object":[],"version":"1"}"#, "원본 미변경")
    }

    @Test("schema: version이 정수형 수치(1.0·1e0)면 허용, 문자열/비정수/Int범위밖이면 위반")
    func schemaAcceptsIntegralNumericVersion() throws {
        func problems(_ json: String) throws -> [MirrorsConfiguration.SchemaProblem] {
            try MirrorsConfiguration.parse(Data(json.utf8)).schemaProblems()
        }
        #expect(try problems(#"{"object":[],"version":1}"#).isEmpty)
        #expect(try problems(#"{"object":[],"version":1.0}"#).isEmpty, "1.0은 정수값 → 허용(SwiftPM parity)")
        #expect(try problems(#"{"object":[],"version":1e0}"#).isEmpty, "1e0도 정수값 → 허용")
        #expect(try problems(#"{"object":[],"version":"1"}"#).contains(.versionMissing), "문자열 version은 위반")
        #expect(try problems(#"{"object":[],"version":1.5}"#).contains(.versionMissing), "비정수는 위반")
        #expect(try problems(#"{"object":[],"version":1e20}"#).contains(.versionMissing), "Int 범위 밖은 위반(SwiftPM Int 디코드 실패)")
    }

    @Test("add: 기존 대상에 형식 불량 항목이 있으면 거부한다(성공 오보 방지)")
    func writeRejectsTargetWithMalformedEntry() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        // object 배열·version 정상이나 항목에 mirror 문자열이 누락(SwiftPM/doctor가 거부).
        io.files[path] = #"{"object":[{"original":"https://github.com/x/y"}],"version":1}"#
        #expect(throws: (any Error).self) {
            try MirrorSetup.planAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b", path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == #"{"object":[{"original":"https://github.com/x/y"}],"version":1}"#, "원본 미변경")
    }

    @Test("add: scheme-relative userinfo(//token@host:port/)는 거부한다(토큰 기록 방지)")
    func addRejectsSchemeRelativeUserinfo() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        #expect(throws: (any Error).self) {
            try MirrorSetup.runAdd(original: "https://github.com/a/b",
                                   mirror: "//ghp_TOKEN@github.com:443/org/repo", path: path, now: Self.now, io: io)
        }
        #expect(io.files[path] == nil, "거부 시 파일 미생성(토큰 미기록)")
    }

    @Test("doctor: 저장된 엔드포인트에 앞뒤 공백이 있으면 문제로 보고한다(SwiftPM literal 매칭 실패)")
    func doctorFlagsWhitespaceEndpoint() {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        // original에 앞뒤 공백(수동 편집) — validateEndpoint는 trim 통과하나 SwiftPM은 literal 매칭.
        io.files[path] = #"{"object":[{"original":" https://github.com/a/b ","mirror":"https://registry.test/a/b"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .hasIssues); #expect(!report.isHealthy)
        #expect(report.issues.contains { $0.contains("앞뒤 공백") })
    }

    @Test("import: 빈 소스여도 기존 대상이 SwiftPM-로드 불가면 거부한다(no-op 성공 오보 방지)")
    func importEmptyStillValidatesTarget() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":{},"version":1}"#   // 스키마 위반 대상
        #expect(throws: (any Error).self) {
            try MirrorSetup.planImport(fromContents: #"{"object":[],"version":1}"#, path: path, now: Self.now, io: io)
        }
    }

    @Test("add: 기존 대상에 앞뒤 공백 엔드포인트/중복이 있으면 거부한다(doctor와 동일 기준)")
    func writeRejectsUnhealthyTargetEndpoints() throws {
        // 공백 낀 엔드포인트(SwiftPM literal 매칭 실패 — doctor가 unhealthy로 보는 대상).
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[{"original":" https://github.com/x/y ","mirror":"https://registry.test/x/y"}],"version":1}"#
        #expect(throws: (any Error).self) {
            try MirrorSetup.planAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b", path: path, now: Self.now, io: io)
        }
        #expect(io.files[path]?.contains(" https://github.com/x/y ") == true, "원본 미변경")
    }

    @Test("doctor: SwiftPM이 받는 bare 상대경로/식별자 미러(vendor/lib·apple/swift-nio)는 건강하다")
    func doctorAcceptsBareRelativePaths() {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        io.files[path] = #"{"object":[{"original":"apple/swift-nio","mirror":"vendor/lib"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .ok, "SwiftPM이 받는 bare 상대경로/식별자를 거짓 거부하지 않음")
        #expect(report.isHealthy)
    }

    @Test("add: bare 상대경로 미러는 허용하되 자격증명 든 값은 여전히 거부한다")
    func addAllowsBarePathButRejectsCredentials() throws {
        let io = MemIO()
        // bare 상대경로 미러 → 허용.
        let path1 = "/p1/mirrors.json"
        let plan = try MirrorSetup.runAdd(original: "https://github.com/apple/swift-nio", mirror: "vendor/swift-nio", path: path1, now: Self.now, io: io)
        #expect(plan.action == .create)
        // 자격증명(user:pass@) → 여전히 거부(슬래시가 있어도 @는 로컬 경로로 취급 안 함).
        let path2 = "/p2/mirrors.json"
        #expect(throws: (any Error).self) {
            try MirrorSetup.runAdd(original: "https://github.com/a/b", mirror: "user:pass@host.com:org/repo", path: path2, now: Self.now, io: io)
        }
        #expect(io.files[path2] == nil)
    }

    @Test("xcodeMirrorsPath: Xcode workspace/project는 xcshareddata 경로를 쓴다")
    func xcodeMirrorsPathRouting() {
        #expect(MirrorSetup.xcodeMirrorsPath(artifactPath: "/proj/App.xcworkspace", kind: .xcodeWorkspace)
                == "/proj/App.xcworkspace/xcshareddata/swiftpm/configuration/mirrors.json")
        #expect(MirrorSetup.xcodeMirrorsPath(artifactPath: "/proj/App.xcodeproj", kind: .xcodeProjectOnly)
                == "/proj/App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/configuration/mirrors.json")
    }

    @Test("import: 소스의 공백-변형 중복 original은 first-wins로 정규화 dedupe한다")
    func importWhitespaceDuplicateFirstWins() throws {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        // "X" 다음에 " X "(공백 변형) — 정규화 키로 dedupe해 첫 항목(first) 미러가 이겨야 한다.
        let source = #"{"object":[{"original":"https://github.com/a/b","mirror":"https://registry.test/first"},{"original":" https://github.com/a/b ","mirror":"https://registry.test/second"}],"version":1}"#
        let plan = try MirrorSetup.planImport(fromContents: source, path: path, now: Self.now, io: io)
        try FileSafety.apply(plan, io: io)
        let written = try MirrorsConfiguration.parse(Data((io.files[path] ?? "").utf8))
        #expect(written.mappings.count == 1)
        #expect(written.mappings.first?.mirror == "https://registry.test/first", "공백 변형에도 첫 항목이 이긴다")
    }

    @Test("add: 기존 대상이 잘못된 UTF-8이면 거부한다(손실 정규화·덮어쓰기 방지)")
    func writeRejectsInvalidUTF8Target() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mirror-add-utf8-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("mirrors.json")
        var bytes = Array(#"{"object":[],"version":1,"x":"#.utf8)
        bytes += [0x22, 0xFF, 0x22, 0x7D]   // 잘못된 바이트 0xFF
        try Data(bytes).write(to: file)
        let io = FileManagerFileSafetyIO()
        #expect(throws: (any Error).self) {
            try MirrorSetup.planAdd(original: "https://github.com/a/b", mirror: "https://registry.test/a/b", path: file.path, now: Self.now, io: io)
        }
        // 원본 바이트 미변경(정규화·덮어쓰기 안 함).
        #expect(try Data(contentsOf: file) == Data(bytes))
    }

    @Test("doctor: 자격증명이 든 엔드포인트를 문제로 보고하되 값은 노출하지 않는다")
    func doctorFlagsCredentialsWithoutLeaking() {
        let io = MemIO()
        let path = "/proj/mirrors.json"
        // 수동 편집으로 자격증명이 섞인 mirrors.json(정상 경로로는 저장 불가하나 방어).
        io.files[path] = #"{"object":[{"original":"https://user:secret@github.com/a/b","mirror":"https://registry.test/a/b"}],"version":1}"#
        let report = MirrorSetup.doctor(path: path, io: io)
        #expect(report.status == .hasIssues)
        #expect(!report.isHealthy)
        #expect(report.issues.contains { $0.contains("매핑 #1") }, "인덱스로 위치 표시")
        #expect(!report.issues.contains { $0.contains("secret") }, "자격증명 값 미노출")
    }
}
