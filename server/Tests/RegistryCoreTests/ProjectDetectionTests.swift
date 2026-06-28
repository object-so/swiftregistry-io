import Foundation
import Testing
@testable import RegistryCore

/// 프로젝트 종류 탐지(#57) — 주입 가능한 stub FS로 결정적 단위 테스트 + 실제 FileManager로 통합 테스트.
@Suite("프로젝트 종류 탐지")
struct ProjectDetectionTests {
    /// 테스트용 인메모리 파일시스템(실제 FS 없이 탐지 규칙을 검증).
    private struct StubFileSystem: ProjectFileSystem {
        var dirs: Set<String> = []
        var files: Set<String> = []
        var listing: [String: [String]] = [:]
        func isDirectory(_ path: String) -> Bool { dirs.contains(path) }
        func isFile(_ path: String) -> Bool { files.contains(path) }
        func entries(of directory: String) -> [String] { listing[directory] ?? [] }
    }

    @Test("디렉터리 내용으로 세 종류를 탐지하고 주요 경로를 해석한다")
    func detectsThreeKindsFromDirectory() throws {
        let pkg = StubFileSystem(dirs: ["/p"], files: ["/p/Package.swift"], listing: ["/p": ["Package.swift", "Sources"]])
        let pkgResult = try ProjectDetector.detect(at: "/p", fileSystem: pkg)
        #expect(pkgResult == ProjectDetection(kind: .swiftPackage, primaryPath: "/p/Package.swift", root: "/p"))

        let ws = StubFileSystem(dirs: ["/p", "/p/App.xcworkspace"], listing: ["/p": ["App.xcworkspace"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: ws)
            == ProjectDetection(kind: .xcodeWorkspace, primaryPath: "/p/App.xcworkspace", root: "/p"))

        let proj = StubFileSystem(dirs: ["/p", "/p/App.xcodeproj"], listing: ["/p": ["App.xcodeproj"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: proj)
            == ProjectDetection(kind: .xcodeProjectOnly, primaryPath: "/p/App.xcodeproj", root: "/p"))
    }

    @Test("빈/무관 디렉터리는 unknown(주요 경로 없음)이다")
    func unknownWhenNoProjectArtifacts() throws {
        let fs = StubFileSystem(dirs: ["/p"], listing: ["/p": ["README.md", "src"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: fs)
            == ProjectDetection(kind: .unknown, primaryPath: nil, root: "/p"))
    }

    @Test("우선순위: Package.swift > *.xcworkspace > *.xcodeproj")
    func precedenceRules() throws {
        // 셋 다 있으면 swiftPackage(SwiftPM이 registries.json으로 설정되므로 우선).
        let all = StubFileSystem(
            dirs: ["/p", "/p/App.xcworkspace", "/p/App.xcodeproj"],
            files: ["/p/Package.swift"],
            listing: ["/p": ["Package.swift", "App.xcworkspace", "App.xcodeproj"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: all).kind == .swiftPackage)

        // workspace + project(Package.swift 없음)면 workspace 우선(xcodeProjectOnly가 아니다).
        let wsAndProj = StubFileSystem(
            dirs: ["/p", "/p/App.xcworkspace", "/p/App.xcodeproj"],
            listing: ["/p": ["App.xcworkspace", "App.xcodeproj"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: wsAndProj).kind == .xcodeWorkspace)
    }

    @Test("동일 종류가 여럿이면 정렬상 첫 항목을 결정적으로 고른다")
    func deterministicSelectionAmongDuplicates() throws {
        let fs = StubFileSystem(
            dirs: ["/p", "/p/A.xcodeproj", "/p/B.xcodeproj"],
            listing: ["/p": ["B.xcodeproj", "A.xcodeproj"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: fs).primaryPath == "/p/A.xcodeproj")
    }

    @Test("경로가 프로젝트 산출물(파일/번들)을 직접 가리키면 부모를 root로 정규화한다")
    func detectsWhenPathPointsDirectlyAtArtifact() throws {
        let pkg = StubFileSystem(dirs: ["/p"], files: ["/p/Package.swift"])
        #expect(try ProjectDetector.detect(at: "/p/Package.swift", fileSystem: pkg)
            == ProjectDetection(kind: .swiftPackage, primaryPath: "/p/Package.swift", root: "/p"))

        let ws = StubFileSystem(dirs: ["/p/App.xcworkspace"])
        #expect(try ProjectDetector.detect(at: "/p/App.xcworkspace", fileSystem: ws)
            == ProjectDetection(kind: .xcodeWorkspace, primaryPath: "/p/App.xcworkspace", root: "/p"))

        let proj = StubFileSystem(dirs: ["/p/App.xcodeproj"])
        #expect(try ProjectDetector.detect(at: "/p/App.xcodeproj", fileSystem: proj)
            == ProjectDetection(kind: .xcodeProjectOnly, primaryPath: "/p/App.xcodeproj", root: "/p"))
    }

    @Test("잘못된 경로는 구조화된 진단으로 표현된다")
    func invalidPathsReportDiagnostics() {
        let empty = StubFileSystem()
        #expect(throws: ProjectDetectionError.pathNotFound("/nope")) {
            try ProjectDetector.detect(at: "/nope", fileSystem: empty)
        }
        let file = StubFileSystem(files: ["/p/readme.txt"])
        #expect(throws: ProjectDetectionError.notAProject("/p/readme.txt")) {
            try ProjectDetector.detect(at: "/p/readme.txt", fileSystem: file)
        }
    }

    @Test("산출물의 실제 타입을 확인한다 — 이름만 맞는 디렉터리/일반 파일은 오인하지 않는다")
    func requiresCorrectArtifactType() throws {
        // `Package.swift`가 (잘못된 repo의) 디렉터리면 SwiftPM이 아니라, 실제 디렉터리 번들인 workspace를 고른다.
        let pkgIsDir = StubFileSystem(
            dirs: ["/p", "/p/Package.swift", "/p/App.xcworkspace"],
            listing: ["/p": ["Package.swift", "App.xcworkspace"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: pkgIsDir).kind == .xcodeWorkspace)

        // 이름만 `.xcworkspace`인 stale 일반 파일은 무시하고, 실제 디렉터리 번들인 .xcodeproj를 고른다.
        let staleWorkspace = StubFileSystem(
            dirs: ["/p", "/p/App.xcodeproj"],
            files: ["/p/Stale.xcworkspace"],
            listing: ["/p": ["Stale.xcworkspace", "App.xcodeproj"]])
        #expect(try ProjectDetector.detect(at: "/p", fileSystem: staleWorkspace).kind == .xcodeProjectOnly)
    }

    @Test("cwd의 bare 산출물 경로는 root를 빈 문자열이 아니라 현재 디렉터리(.)로 정규화한다")
    func normalizesBareArtifactRootToCurrentDirectory() throws {
        let pkg = StubFileSystem(files: ["Package.swift"])
        let pkgResult = try ProjectDetector.detect(at: "Package.swift", fileSystem: pkg)
        #expect(pkgResult == ProjectDetection(kind: .swiftPackage, primaryPath: "Package.swift", root: "."))

        let ws = StubFileSystem(dirs: ["App.xcworkspace"])
        #expect(try ProjectDetector.detect(at: "App.xcworkspace", fileSystem: ws).root == ".")
    }

    @Test("findXcodeArtifact: Package.swift 우선순위를 무시하고 mixed root에서도 Xcode 산출물을 찾는다(#60)")
    func findsXcodeArtifactIgnoringPackagePrecedence() {
        // Package.swift가 있어 detect는 swiftPackage지만, findXcodeArtifact는 workspace를 찾는다(우선순위 무시).
        let mixed = StubFileSystem(dirs: ["/r", "/r/App.xcworkspace"], files: ["/r/Package.swift"],
                                   listing: ["/r": ["Package.swift", "App.xcworkspace"]])
        #expect((try? ProjectDetector.detect(at: "/r", fileSystem: mixed))?.kind == .swiftPackage)
        let found = ProjectDetector.findXcodeArtifact(at: "/r", fileSystem: mixed)
        #expect(found?.kind == .xcodeWorkspace)
        #expect(found?.primaryPath == "/r/App.xcworkspace")

        // xcodeproj-only.
        let projectFS = StubFileSystem(dirs: ["/p", "/p/App.xcodeproj"], listing: ["/p": ["App.xcodeproj"]])
        #expect(ProjectDetector.findXcodeArtifact(at: "/p", fileSystem: projectFS)?.primaryPath == "/p/App.xcodeproj")

        // 번들 경로 직접 지정.
        let bundleFS = StubFileSystem(dirs: ["/x/App.xcworkspace"])
        #expect(ProjectDetector.findXcodeArtifact(at: "/x/App.xcworkspace", fileSystem: bundleFS)?.kind == .xcodeWorkspace)

        // Xcode 산출물이 없으면 nil.
        let noneFS = StubFileSystem(dirs: ["/n"], files: ["/n/Package.swift"], listing: ["/n": ["Package.swift"]])
        #expect(ProjectDetector.findXcodeArtifact(at: "/n", fileSystem: noneFS) == nil)
    }

    @Test("실제 FileManager로 임시 픽스처에서 종류를 탐지한다(.xcworkspace/.xcodeproj는 디렉터리 번들)")
    func detectsWithRealFileManager() throws {
        let fm = FileManager.default
        let fs = FileManagerProjectFileSystem()

        // swiftPackage
        let pkgDir = fm.temporaryDirectory.appendingPathComponent("sr-pd-pkg-\(UUID().uuidString)")
        try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: pkgDir) }
        fm.createFile(atPath: pkgDir.appendingPathComponent("Package.swift").path,
                      contents: Data("// swift-tools-version:6.0\n".utf8))
        #expect(try ProjectDetector.detect(at: pkgDir.path, fileSystem: fs).kind == .swiftPackage)

        // xcodeWorkspace(.xcworkspace 디렉터리 번들)
        let wsDir = fm.temporaryDirectory.appendingPathComponent("sr-pd-ws-\(UUID().uuidString)")
        try fm.createDirectory(at: wsDir.appendingPathComponent("App.xcworkspace"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: wsDir) }
        #expect(try ProjectDetector.detect(at: wsDir.path, fileSystem: fs).kind == .xcodeWorkspace)

        // xcodeProjectOnly(.xcodeproj 디렉터리 번들)
        let projDir = fm.temporaryDirectory.appendingPathComponent("sr-pd-proj-\(UUID().uuidString)")
        try fm.createDirectory(at: projDir.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: projDir) }
        let projResult = try ProjectDetector.detect(at: projDir.path, fileSystem: fs)
        #expect(projResult.kind == .xcodeProjectOnly)
        #expect(projResult.primaryPath == projDir.appendingPathComponent("App.xcodeproj").path)

        // 존재하지 않는 경로
        #expect(throws: ProjectDetectionError.self) {
            try ProjectDetector.detect(at: pkgDir.appendingPathComponent("does-not-exist").path, fileSystem: fs)
        }
    }
}
