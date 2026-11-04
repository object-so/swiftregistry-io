import XCTest
import Foundation
import RegistryCore

/// CLI 골격 단계 테스트. 본격적인 명령 파싱/동작 테스트는 Phase 5 후속 이슈(#59~#63)에서 추가한다.
/// 여기서는 `--version` 버전 소스와, `--help`가 Phase 5 개발자 하위 명령을 나열함을 검증한다(#55 골격).
final class RegistryCLITests: XCTestCase {
    func testAdminCreateOwnerParsing() throws {
        let help = try runCLI(["admin", "create-owner", "--email", "reviewer@example.com",
                               "--org-name", "Review", "--org-slug", "review",
                               "--environment", "testing", "--help"])
        XCTAssertEqual(help.code, 0, help.output)
        for option in ["--email", "--org-name", "--org-slug", "--environment"] {
            XCTAssertTrue(help.output.contains(option), help.output)
        }
        let missing = try runCLI(["admin", "create-owner", "--email", "reviewer@example.com"])
        XCTAssertNotEqual(missing.code, 0)
        XCTAssertTrue(missing.output.contains("--org-name"), missing.output)
    }

    func testCLIVersionSource() {
        XCTAssertTrue(SwiftRegistry.version.hasPrefix("0."))
    }

    /// `swiftregistry --help`가 Phase 5 개발자 하위 명령(setup/doctor/analyze/resolve-test)을 나열하는지
    /// 빌드된 바이너리를 서브프로세스로 실행해 검증한다(executable 타깃을 import하지 않고 실제 CLI 표면을 본다).
    func testHelpListsPhase5Subcommands() throws {
        let binary = Self.productsDirectory.appendingPathComponent("swiftregistry")
        let process = Process()
        process.executableURL = binary
        process.arguments = ["--help"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        // 종료를 기다리기 전에 먼저 읽는다 — 순서가 반대면 자식이 파이프 쓰기에서 막혀 서로 기다린다.
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        for sub in ["setup", "doctor", "analyze", "resolve-test"] {
            XCTAssertTrue(output.contains(sub), "swiftregistry --help는 '\(sub)' 하위 명령을 나열해야 한다.\n--- help ---\n\(output)")
        }
        // 기존 서버/자격증명 명령도 함께 노출되는지(회귀 방지).
        XCTAssertTrue(output.contains("serve"))
        XCTAssertTrue(output.contains("login"))
    }

    /// `setup package`가 SwiftPM 패키지에 registries.json을 안전하게 생성하고, `--dry-run`은 디스크를 바꾸지 않으며,
    /// `setup`이 SwiftPM을 자동 탐지해 package로 분기함을 빌드된 바이너리 서브프로세스로 검증한다(#59 통합 테스트).
    func testSetupPackageCreatesRegistriesConfig() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("sr-setup-\(UUID().uuidString)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }
        // SwiftPM 패키지 픽스처.
        fileManager.createFile(atPath: directory.appendingPathComponent("Package.swift").path,
                               contents: Data("// swift-tools-version:6.0\n".utf8))
        let configPath = directory.appendingPathComponent(".swiftpm/configuration/registries.json").path

        // dry-run: 계획만 출력하고 파일을 만들지 않는다.
        let dryRun = try runCLI(["setup", "package", "--path", directory.path, "--url", "https://reg.example.com", "--dry-run"])
        XCTAssertEqual(dryRun.code, 0, dryRun.output)
        XCTAssertTrue(dryRun.output.contains("dry-run"), dryRun.output)
        XCTAssertFalse(fileManager.fileExists(atPath: configPath), "dry-run은 registries.json을 만들지 않아야 한다")

        // 실제 적용: registries.json 생성 + base URL 포함 + 토큰 미기록.
        let apply = try runCLI(["setup", "package", "--path", directory.path, "--url", "https://reg.example.com"])
        XCTAssertEqual(apply.code, 0, apply.output)
        XCTAssertTrue(fileManager.fileExists(atPath: configPath), "registries.json이 생성되어야 한다")
        let contents = String(decoding: try Data(contentsOf: URL(fileURLWithPath: configPath)), as: UTF8.self)
        XCTAssertTrue(contents.contains("https://reg.example.com"), contents)
        XCTAssertFalse(contents.lowercased().contains("token"), "토큰은 파일에 기록되지 않아야 한다")

        // setup 자동 탐지: SwiftPM → package 분기(이미 설정됐으므로 unchanged).
        let auto = try runCLI(["setup", "--path", directory.path, "--url", "https://reg.example.com"])
        XCTAssertEqual(auto.code, 0, auto.output)
        XCTAssertTrue(auto.output.contains("완료") || auto.output.contains("변경 없음"), auto.output)
    }

    /// `setup xcode`가 workspace·xcodeproj-only에 registries.json을 생성하고 캐시 경고를 안내하며, `setup`이 Xcode
    /// 프로젝트를 자동 탐지해 xcode로 분기함을 빌드된 바이너리 서브프로세스로 검증한다(#60 통합 테스트).
    func testSetupXcodeCreatesRegistriesConfig() throws {
        let fileManager = FileManager.default

        // workspace 픽스처(.xcworkspace 디렉터리 번들). 설정은 **Xcode가 읽는 위치**에 써야 한다.
        let workspaceDir = fileManager.temporaryDirectory.appendingPathComponent("sr-xcws-\(UUID().uuidString)")
        try fileManager.createDirectory(at: workspaceDir.appendingPathComponent("App.xcworkspace"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workspaceDir) }
        let workspaceConfig = workspaceDir.appendingPathComponent("App.xcworkspace/xcshareddata/swiftpm/configuration/registries.json").path

        let workspace = try runCLI(["setup", "xcode", "--path", workspaceDir.path, "--url", "https://reg.example.com"])
        XCTAssertEqual(workspace.code, 0, workspace.output)
        XCTAssertTrue(fileManager.fileExists(atPath: workspaceConfig), "workspace의 xcshareddata에 registries.json 생성\n\(workspace.output)")
        XCTAssertTrue(workspace.output.contains("Package.resolved"), "Xcode 캐시 경고 안내\n\(workspace.output)")
        let workspaceContents = String(decoding: try Data(contentsOf: URL(fileURLWithPath: workspaceConfig)), as: UTF8.self)
        XCTAssertTrue(workspaceContents.contains("https://reg.example.com"), workspaceContents)

        // xcodeproj-only 픽스처 + `setup` 자동 탐지 → xcode 분기. 설정은 project.xcworkspace 안에 써야 한다.
        let projectDir = fileManager.temporaryDirectory.appendingPathComponent("sr-xcproj-\(UUID().uuidString)")
        try fileManager.createDirectory(at: projectDir.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: projectDir) }
        let projectConfig = projectDir.appendingPathComponent("App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/configuration/registries.json").path

        let auto = try runCLI(["setup", "--path", projectDir.path, "--url", "https://reg.example.com"])
        XCTAssertEqual(auto.code, 0, auto.output)
        XCTAssertTrue(fileManager.fileExists(atPath: projectConfig), "xcodeproj의 project.xcworkspace에 registries.json 생성\n\(auto.output)")
        XCTAssertTrue(auto.output.contains("Package.resolved"), "자동 탐지가 xcode로 분기해 캐시 경고 출력\n\(auto.output)")

        // mixed root(Package.swift + App.xcworkspace 공존)에서도 `setup xcode`는 workspace를 찾아 구성한다(#60 P2).
        let mixedDir = fileManager.temporaryDirectory.appendingPathComponent("sr-xcmix-\(UUID().uuidString)")
        try fileManager.createDirectory(at: mixedDir.appendingPathComponent("App.xcworkspace"), withIntermediateDirectories: true)
        fileManager.createFile(atPath: mixedDir.appendingPathComponent("Package.swift").path, contents: Data("// swift-tools-version:6.0\n".utf8))
        defer { try? fileManager.removeItem(at: mixedDir) }
        let mixedConfig = mixedDir.appendingPathComponent("App.xcworkspace/xcshareddata/swiftpm/configuration/registries.json").path
        let mixed = try runCLI(["setup", "xcode", "--path", mixedDir.path, "--url", "https://reg.example.com"])
        XCTAssertEqual(mixed.code, 0, mixed.output)
        XCTAssertTrue(fileManager.fileExists(atPath: mixedConfig), "mixed root에서도 workspace에 구성\n\(mixed.output)")
    }

    /// `doctor`가 잘못된 경로를 오류(종료 코드 1)로 진단하고, 설정된 프로젝트는 오류 없이(종료 코드 0) 보고하며
    /// 자격증명 값을 노출하지 않음을 빌드된 바이너리 서브프로세스로 검증한다(#61 통합 테스트).
    func testDoctorDiagnosesPathsAndConfiguration() throws {
        let fileManager = FileManager.default

        // 존재하지 않는 경로 → 오류 → 종료 코드 1(핵심 Acceptance).
        let bad = try runCLI(["doctor", "--path", "/sr-nonexistent-\(UUID().uuidString)"])
        XCTAssertEqual(bad.code, 1, bad.output)
        XCTAssertTrue(bad.output.contains("[오류]"), bad.output)

        // 설정된 SwiftPM 패키지 → 오류 없음(인증 미선언 경고는 가능) → 종료 코드 0.
        let directory = fileManager.temporaryDirectory.appendingPathComponent("sr-doc-\(UUID().uuidString)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }
        fileManager.createFile(atPath: directory.appendingPathComponent("Package.swift").path,
                               contents: Data("// swift-tools-version:6.0\n".utf8))
        _ = try runCLI(["setup", "package", "--path", directory.path, "--url", "https://reg.example.com"])

        let doctor = try runCLI(["doctor", "--path", directory.path])
        XCTAssertEqual(doctor.code, 0, "설정된 프로젝트는 오류 없음\n\(doctor.output)")
        XCTAssertTrue(doctor.output.contains("기본 레지스트리"), doctor.output)
        XCTAssertFalse(doctor.output.contains("ghp_"), "자격증명 값 미노출")
    }

    /// `analyze`가 Package.resolved의 Git↔registry 충돌을 탐지해 종료 코드 1로 보고하고(핵심 Acceptance), 충돌이
    /// 없으면 0으로 끝나며, 어떤 파일도 변경하지 않음을 빌드된 바이너리 서브프로세스로 검증한다(#62 통합 테스트).
    func testAnalyzeDetectsGitRegistryConflicts() throws {
        let fileManager = FileManager.default
        // 실제 HOME의 ~/.swiftpm/configuration/registries.json이 분석 결과를 오염시키지 않도록 빈 임시 HOME으로 격리한다(R4-4).
        let home = fileManager.temporaryDirectory.appendingPathComponent("sr-home-\(UUID().uuidString)")
        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: home) }
        func analyze(_ path: String) throws -> (output: String, code: Int32) { try runCLI(["analyze", "--path", path], home: home.path) }

        let directory = fileManager.temporaryDirectory.appendingPathComponent("sr-analyze-\(UUID().uuidString)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }
        fileManager.createFile(atPath: directory.appendingPathComponent("Package.swift").path,
                               contents: Data("// swift-tools-version:6.0\n".utf8))
        // registry로 mona.LinkedList, Git으로 동일 패키지(github.com/mona/LinkedList) → 충돌.
        let resolved = """
        {"pins":[
          {"identity":"mona.linkedlist","kind":"registry","location":"mona.LinkedList"},
          {"identity":"linkedlist","kind":"remoteSourceControl","location":"https://github.com/mona/LinkedList.git"}
        ],"version":2}
        """
        let resolvedPath = directory.appendingPathComponent("Package.resolved")
        fileManager.createFile(atPath: resolvedPath.path, contents: Data(resolved.utf8))
        let before = try Data(contentsOf: resolvedPath)

        // Package.resolved 없는 빈 디렉터리(다른 곳) → 오류(코드 1) + 안내.
        let noResolvedDir = fileManager.temporaryDirectory.appendingPathComponent("sr-analyze-empty-\(UUID().uuidString)")
        try fileManager.createDirectory(at: noResolvedDir, withIntermediateDirectories: true)
        fileManager.createFile(atPath: noResolvedDir.appendingPathComponent("Package.swift").path, contents: Data("// swift-tools-version:6.0\n".utf8))
        defer { try? fileManager.removeItem(at: noResolvedDir) }
        let missing = try analyze(noResolvedDir.path)
        XCTAssertEqual(missing.code, 1, missing.output)
        XCTAssertTrue(missing.output.contains("Package.resolved"), missing.output)

        // 충돌 탐지 → 종료 코드 1 + [오류] 보고.
        let conflict = try analyze(directory.path)
        XCTAssertEqual(conflict.code, 1, conflict.output)
        XCTAssertTrue(conflict.output.contains("[오류]"), conflict.output)
        XCTAssertTrue(conflict.output.contains("mona.linkedlist"), conflict.output)
        // 읽기 전용: Package.resolved가 바뀌지 않아야 한다.
        XCTAssertEqual(try Data(contentsOf: resolvedPath), before, "analyze는 어떤 파일도 변경하지 않아야 한다")

        // 충돌 없는 그래프 → 종료 코드 0 + OK.
        let clean = """
        {"pins":[{"identity":"argumentparser","kind":"remoteSourceControl","location":"https://github.com/apple/swift-argument-parser.git"}],"version":2}
        """
        fileManager.createFile(atPath: resolvedPath.path, contents: Data(clean.utf8))
        let ok = try analyze(directory.path)
        XCTAssertEqual(ok.code, 0, ok.output)
        XCTAssertTrue(ok.output.contains("충돌이 발견되지 않았습니다"), ok.output)

        // registries.json이 손상돼 있으면 조용히 [OK] 처리하지 않고 경고로 surface한다(R2-2).
        let configDir = directory.appendingPathComponent(".swiftpm/configuration")
        try fileManager.createDirectory(at: configDir, withIntermediateDirectories: true)
        fileManager.createFile(atPath: configDir.appendingPathComponent("registries.json").path, contents: Data("{not valid json".utf8))
        let malformed = try analyze(directory.path)
        XCTAssertEqual(malformed.code, 0, malformed.output)   // 충돌은 없으므로 0이되,
        XCTAssertTrue(malformed.output.contains("파싱하지 못했습니다"), "손상된 registries.json은 경고로 표시\n\(malformed.output)")

        // 사용자-레벨(임시 HOME) registries.json이 $HOME으로 읽혀 병합됨을 검증한다(R3·R6). 로컬 손상 config는 제거하고,
        // 사용자-레벨에 mona scope를 매핑 → mona git pin이 fallback 경고로 surface되면 사용자 설정이 읽힌 것.
        try? fileManager.removeItem(at: configDir)
        let userConfigDir = home.appendingPathComponent(".swiftpm/configuration")
        try fileManager.createDirectory(at: userConfigDir, withIntermediateDirectories: true)
        fileManager.createFile(atPath: userConfigDir.appendingPathComponent("registries.json").path,
                               contents: Data(#"{"registries":{"mona":{"url":"https://reg.example.com"}},"authentication":{},"version":1}"#.utf8))
        let gitOnly = #"{"pins":[{"identity":"linkedlist","kind":"remoteSourceControl","location":"https://github.com/mona/LinkedList.git"}],"version":2}"#
        fileManager.createFile(atPath: resolvedPath.path, contents: Data(gitOnly.utf8))
        let userMerged = try analyze(directory.path)
        XCTAssertEqual(userMerged.code, 0, userMerged.output)
        XCTAssertTrue(userMerged.output.contains("해석될 수 있습니다"), "사용자-레벨 mona 매핑($HOME)이 병합돼 fallback 경고\n\(userMerged.output)")
    }

    /// `resolve-test`가 프로젝트 종류를 알 수 없으면 건너뜀(종료 코드 0)으로 보고하고, 의존성 없는 SwiftPM 패키지는 실제
    /// `swift package resolve`를 실행해 성공(종료 코드 0)으로 보고함을 빌드된 바이너리 서브프로세스로 검증한다(#63 통합).
    func testResolveTestRunsAndSkips() throws {
        let fileManager = FileManager.default

        // 프로젝트 아님 → 건너뜀(종료 코드 0) + 안내.
        let empty = fileManager.temporaryDirectory.appendingPathComponent("sr-rt-empty-\(UUID().uuidString)")
        try fileManager.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: empty) }
        let skip = try runCLI(["resolve-test", "--path", empty.path])
        XCTAssertEqual(skip.code, 0, skip.output)
        XCTAssertTrue(skip.output.contains("건너뜀"), skip.output)

        // 의존성 없는 SwiftPM 패키지 → 실제 `swift package resolve` 실행 → 성공(네트워크 불필요).
        let pkg = fileManager.temporaryDirectory.appendingPathComponent("sr-rt-pkg-\(UUID().uuidString)")
        try fileManager.createDirectory(at: pkg, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: pkg) }
        let manifest = """
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(name: "RT")
        """
        fileManager.createFile(atPath: pkg.appendingPathComponent("Package.swift").path, contents: Data(manifest.utf8))
        let ok = try runCLI(["resolve-test", "--path", pkg.path])
        XCTAssertEqual(ok.code, 0, "의존성 없는 패키지는 resolve 성공\n\(ok.output)")
        XCTAssertTrue(ok.output.contains("성공"), ok.output)

        // 상대경로 --path도 절대경로로 정규화해 올바르게 resolve한다(R1-1) — 자식 cwd를 패키지 부모로, --path는 디렉터리 이름만.
        let relative = try runCLI(["resolve-test", "--path", pkg.lastPathComponent], cwd: pkg.deletingLastPathComponent().path)
        XCTAssertEqual(relative.code, 0, "상대경로 --path도 성공\n\(relative.output)")
        XCTAssertTrue(relative.output.contains("성공"), relative.output)
    }

    /// 빌드된 `swiftregistry` 바이너리를 서브프로세스로 실행해 표준출력/에러와 종료 코드를 돌려준다.
    /// `mirror check`(no-github-required 진단, #76)가 공개 호스트 의존을 위반으로 종료 코드 1에 매핑하고, 미러 매핑으로
    /// 해소되면 통과(0)함을 빌드된 바이너리로 검증한다(완료 기준: github fixture→위반+비제로 / mirror-map→pass+0 / 플래그 조합).
    func testMirrorCheckDiagnosesPublicHostDependencies() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-\(UUID().uuidString)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }
        fileManager.createFile(atPath: directory.appendingPathComponent("Package.swift").path,
                               contents: Data("// swift-tools-version:6.0\n".utf8))
        // 공개 호스트(github) 1 + 내부 호스트(비공개) 1.
        let resolved = """
        {"pins":[
          {"identity":"swift-nio","kind":"remoteSourceControl","location":"https://github.com/apple/swift-nio.git","state":{"revision":"a","version":"2.0.0"}},
          {"identity":"toolkit","kind":"remoteSourceControl","location":"https://git.internal.acme.com/team/toolkit.git","state":{"revision":"b","version":"1.0.0"}}
        ],"version":3}
        """
        fileManager.createFile(atPath: directory.appendingPathComponent("Package.resolved").path, contents: Data(resolved.utf8))
        let path = directory.path

        // 플래그 없음 → 사용 오류(비-제로).
        XCTAssertEqual(try runCLI(["mirror", "check", "--path", path]).code, 1, "플래그 최소 1개 필요")

        // --deny-public-host → github 위반, 내부 호스트 OK, 종료 코드 1.
        let deny = try runCLI(["mirror", "check", "--path", path, "--deny-public-host"])
        XCTAssertEqual(deny.code, 1, "공개 호스트 의존은 위반(비-제로).\n\(deny.output)")
        XCTAssertTrue(deny.output.contains("github.com/apple/swift-nio"))
        XCTAssertTrue(deny.output.contains("위반"))
        XCTAssertFalse(deny.output.contains("[위반] https://git.internal.acme.com"), "내부 호스트는 위반 아님")

        // --fail-on-registry-miss + mirror-map(swift-nio 해소) → 위반 없음, 종료 코드 0.
        let mapPath = directory.appendingPathComponent("map.json").path
        fileManager.createFile(atPath: mapPath, contents: Data(#"{"mappings":[{"repositoryURL":"https://github.com/apple/swift-nio","scope":"apple","name":"swift-nio"}]}"#.utf8))
        let pass = try runCLI(["mirror", "check", "--path", path, "--fail-on-registry-miss", "--mirror-map", mapPath])
        XCTAssertEqual(pass.code, 0, "미러로 해소되면 통과(0).\n\(pass.output)")
        XCTAssertTrue(pass.output.contains("통과"))

        // 같은 상황에서 --deny-public-host는 매핑 여부와 무관하게 여전히 위반(공개 호스트 존재 자체).
        let denyEvenResolved = try runCLI(["mirror", "check", "--path", path, "--deny-public-host", "--mirror-map", mapPath])
        XCTAssertEqual(denyEvenResolved.code, 1, "--deny-public-host는 미러 해소돼도 공개 호스트면 위반")

        // --json 출력(기계 판독): 위반 카운트·passed.
        let json = try runCLI(["mirror", "check", "--path", path, "--deny-public-host", "--json"])
        XCTAssertEqual(json.code, 1)
        XCTAssertTrue(json.output.contains("\"passed\" : false"))
        XCTAssertTrue(json.output.contains("\"violationCount\" : 1"))
        XCTAssertTrue(json.output.contains("registry_miss"))
    }

    /// `mirror check`는 **fail-closed**여야 한다(#76 리뷰 F1·F2): Package.resolved를 못 찾거나, 원격 pin URL이 파싱
    /// 불가(자격증명 URL 등)면 조용히 통과하지 않고 위반/실패로 종료한다. 자격증명은 출력에 노출하지 않는다.
    func testMirrorCheckFailsClosedOnMissingLockfileAndUnparseablePins() throws {
        let fileManager = FileManager.default
        let dir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-fc-\(UUID().uuidString)")
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: dir) }
        // 의존성을 **선언한** manifest — 선언이 있는데 lockfile이 없으면 fail-closed여야 한다(R2-3의 dep-free 예외와 구분).
        fileManager.createFile(atPath: dir.appendingPathComponent("Package.swift").path, contents: Data("""
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(name: "fc", dependencies: [.package(url: "https://github.com/apple/swift-nio.git", from: "2.0.0")])
        """.utf8))
        let path = dir.path

        // F1: 의존성 선언은 있는데 Package.resolved 없음 → 통과(0)가 아니라 실패(비-제로).
        let missing = try runCLI(["mirror", "check", "--path", path, "--deny-public-host"])
        XCTAssertEqual(missing.code, 1, "선언된 의존성의 lockfile이 없으면 게이트 통과 금지(false-green 방지).\n\(missing.output)")

        // F2: 자격증명이 든 원격 pin URL(파싱 불가) → 위반으로 실패, 자격증명(SECRET)은 출력에 미노출.
        let resolved = """
        {"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://x-access-token:SECRET@github.com/apple/swift-nio.git","state":{"revision":"a"}}],"version":3}
        """
        fileManager.createFile(atPath: dir.appendingPathComponent("Package.resolved").path, contents: Data(resolved.utf8))
        let creds = try runCLI(["mirror", "check", "--path", path, "--deny-public-host"])
        XCTAssertEqual(creds.code, 1, "자격증명이 든 원격 의존은 위반(fail-closed).\n\(creds.output)")
        XCTAssertTrue(creds.output.contains("credentialed"), "http userinfo(토큰)는 credentialed로 분류")
        XCTAssertFalse(creds.output.contains("SECRET"), "자격증명은 출력에 노출하지 않는다")

        // R4-3: JSON의 status는 #72 계약 값(not_public/resolved/registry_miss)만 — 평가 불가 사유는 별도 reason 필드.
        let credsJSON = try runCLI(["mirror", "check", "--path", path, "--deny-public-host", "--json"])
        XCTAssertEqual(credsJSON.code, 1)
        XCTAssertTrue(credsJSON.output.contains("\"reason\" : \"credentialed\""), "평가 불가 사유는 reason 필드로.\n\(credsJSON.output)")
        XCTAssertFalse(credsJSON.output.contains("\"status\" : \"credentialed\""), "status에 계약 외 값 금지(R4-3).\n\(credsJSON.output)")

        // R5-3: git:// 스킴의 userinfo도 토큰 벡터 — http(s)만 검사하면 우회된다(ssh 관례 사용자명은 계속 허용).
        try fileManager.removeItem(at: dir.appendingPathComponent("Package.resolved"))
        fileManager.createFile(atPath: dir.appendingPathComponent("Package.resolved").path,
                               contents: Data(#"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"git://ghp_SECRET2@github.com/apple/swift-nio.git","state":{"revision":"a"}}],"version":3}"#.utf8))
        let gitCreds = try runCLI(["mirror", "check", "--path", path, "--deny-public-host"])
        XCTAssertEqual(gitCreds.code, 1, "git:// userinfo(토큰)도 credentialed 위반.\n\(gitCreds.output)")
        XCTAssertTrue(gitCreds.output.contains("credentialed"))
        XCTAssertFalse(gitCreds.output.contains("ghp_SECRET2"), "자격증명 미노출")

        // G1: mixed root(Package.swift + .xcworkspace)에서 Xcode Package.resolved가 없으면 — root만 검사하고 통과하지 않고 실패.
        let workspace = dir.appendingPathComponent("App.xcworkspace")
        try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
        // dir/Package.resolved(위에서 만든 자격증명 pin)를 정상 pin으로 **명시 삭제 후** 교체해 root는 통과 가능하게 두고
        // Xcode 위치만 비운다 — 교체 실패로 stale credentialed pin이 남아 "다른 이유로" 실패해도 통과하는 약한 단언을
        // 막는다(#76 리뷰 R2-2: 실패 원인을 Xcode lockfile 부재로 고정).
        try fileManager.removeItem(at: dir.appendingPathComponent("Package.resolved"))
        fileManager.createFile(atPath: dir.appendingPathComponent("Package.resolved").path,
                               contents: Data(#"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://git.internal.acme.com/team/nio.git","state":{"revision":"a"}}],"version":3}"#.utf8))
        let mixedMissing = try runCLI(["mirror", "check", "--path", path, "--deny-public-host"])
        XCTAssertEqual(mixedMissing.code, 1, "mixed root에서 Xcode lockfile이 없으면 통과 금지(그래프 미검증).\n\(mixedMissing.output)")
        XCTAssertTrue(mixedMissing.output.contains("[Xcode]") && mixedMissing.output.contains("찾을 수 없습니다"),
                      "실패 원인이 Xcode lockfile 부재여야 한다(다른 원인으로 우연히 실패하면 안 됨).\n\(mixedMissing.output)")
        XCTAssertFalse(mixedMissing.output.contains("credentialed"), "root fixture 교체가 적용돼야 한다(stale credentialed pin 잔존 금지)")
    }

    /// #76 리뷰 R2-3: 의존성 선언이 전혀 없는 프로젝트는 SwiftPM이 Package.resolved를 만들지 않는다(dep-free) —
    /// lockfile 부재를 무조건 실패로 만들면 영구 false-fail. 선언 없음이 **증명**되면 통과, 선언이 있으면 fail-closed 유지.
    func testMirrorCheckExemptsDependencyFreeProjectsWithoutLockfile() throws {
        let fileManager = FileManager.default

        // (a) 의존성 선언 없는 SwiftPM 패키지 + lockfile 없음 → 통과(0).
        let dir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-df-\(UUID().uuidString)")
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: dir) }
        fileManager.createFile(atPath: dir.appendingPathComponent("Package.swift").path,
                               contents: Data("// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: \"df\")\n".utf8))
        let pass = try runCLI(["mirror", "check", "--path", dir.path, "--deny-public-host"])
        XCTAssertEqual(pass.code, 0, "dep-free 패키지는 lockfile 없이 통과해야 한다.\n\(pass.output)")

        // (b) SPM 패키지 참조 없는 Xcode 프로젝트 + lockfile 없음 → 통과(0).
        let xdir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-dfx-\(UUID().uuidString)")
        try fileManager.createDirectory(at: xdir.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: xdir) }
        fileManager.createFile(atPath: xdir.appendingPathComponent("App.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = {}; }\n".utf8))
        let xpass = try runCLI(["mirror", "check", "--path", xdir.path, "--deny-public-host"])
        XCTAssertEqual(xpass.code, 0, "SPM 참조 없는 Xcode 프로젝트도 lockfile 없이 통과해야 한다.\n\(xpass.output)")

        // (c) Xcode 프로젝트에 SwiftPackageReference가 선언돼 있으면 lockfile 필수(fail-closed 유지) → 실패(1).
        fileManager.createFile(atPath: xdir.appendingPathComponent("App.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = { X = { isa = XCRemoteSwiftPackageReference; }; }; }\n".utf8))
        let xfail = try runCLI(["mirror", "check", "--path", xdir.path, "--deny-public-host"])
        XCTAssertEqual(xfail.code, 1, "SPM 참조가 선언된 Xcode 프로젝트는 lockfile 없이 통과 금지.\n\(xfail.output)")

        // (d) #76 리뷰 R3-1: `.package (url:` — 공백이 낀 **유효 Swift 선언**을 dep-free로 오판하면 안 된다(정확
        // substring이 아니라 whitespace-tolerant 감지). 선언이 있으므로 lockfile 없으면 실패(1).
        let wdir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-dfw-\(UUID().uuidString)")
        try fileManager.createDirectory(at: wdir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: wdir) }
        fileManager.createFile(atPath: wdir.appendingPathComponent("Package.swift").path, contents: Data("""
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(name: "w", dependencies: [.package (url: "https://github.com/apple/swift-nio.git", from: "2.0.0")])
        """.utf8))
        let wfail = try runCLI(["mirror", "check", "--path", wdir.path, "--deny-public-host"])
        XCTAssertEqual(wfail.code, 1, "공백 낀 .package ( 선언도 의존성 선언 — dep-free 오판 금지.\n\(wfail.output)")

        // (e) #76 리뷰 R5-1: 로컬 path 전용 의존만 선언한 패키지 — SwiftPM은 lockfile을 만들지 않는다(실증) → 통과.
        // 로컬 의존의 manifest까지 **재귀 검사**해 원격 선언이 없음을 증명한 경우에만 면제한다.
        let pdir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-dfp-\(UUID().uuidString)")
        try fileManager.createDirectory(at: pdir.appendingPathComponent("Dep"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: pdir) }
        fileManager.createFile(atPath: pdir.appendingPathComponent("Package.swift").path, contents: Data("""
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(name: "p", dependencies: [.package(path: "Dep")])
        """.utf8))
        fileManager.createFile(atPath: pdir.appendingPathComponent("Dep/Package.swift").path,
                               contents: Data("// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name: \"Dep\")\n".utf8))
        let ppass = try runCLI(["mirror", "check", "--path", pdir.path, "--deny-public-host"])
        XCTAssertEqual(ppass.code, 0, "로컬 path 전용 의존(전이 원격 없음)은 lockfile 없이 통과.\n\(ppass.output)")

        // (f) 로컬 의존의 manifest가 원격(url:)을 선언하면 — 전이 그래프가 미검증이므로 lockfile 요구 유지(fail-closed).
        fileManager.createFile(atPath: pdir.appendingPathComponent("Dep/Package.swift").path, contents: Data("""
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(name: "Dep", dependencies: [.package(url: "https://github.com/apple/swift-nio.git", from: "2.0.0")])
        """.utf8))
        let pfail = try runCLI(["mirror", "check", "--path", pdir.path, "--deny-public-host"])
        XCTAssertEqual(pfail.code, 1, "로컬 의존의 전이 원격 선언은 fail-closed(lockfile 필요).\n\(pfail.output)")
    }

    /// #76 리뷰 R5-2: 워크스페이스 멤버 비교는 **전체 경로**로 — 중첩 멤버(`Sub/App.xcodeproj`)와 이름만 같은
    /// 루트의 독립 `App.xcodeproj`를 혼동하면 독립 프로젝트의 그래프가 검사에서 빠진다(게이트 우회).
    func testMirrorCheckComparesWorkspaceMembersByFullPath() throws {
        let fileManager = FileManager.default
        let dir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-fp-\(UUID().uuidString)")
        let workspace = dir.appendingPathComponent("App.xcworkspace")
        let wsLock = workspace.appendingPathComponent("xcshareddata/swiftpm")
        try fileManager.createDirectory(at: wsLock, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: dir) }
        // 워크스페이스는 **중첩** 멤버(Sub/App.xcodeproj)만 참조하고 자체 lockfile은 유효.
        fileManager.createFile(atPath: workspace.appendingPathComponent("contents.xcworkspacedata").path, contents: Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Workspace version = "1.0">
           <FileRef location = "group:Sub/App.xcodeproj"></FileRef>
        </Workspace>
        """.utf8))
        fileManager.createFile(atPath: wsLock.appendingPathComponent("Package.resolved").path,
                               contents: Data(#"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://git.internal.acme.com/team/nio.git","state":{"revision":"a"}}],"version":3}"#.utf8))
        try fileManager.createDirectory(at: dir.appendingPathComponent("Sub/App.xcodeproj"), withIntermediateDirectories: true)
        fileManager.createFile(atPath: dir.appendingPathComponent("Sub/App.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = { X = { isa = XCRemoteSwiftPackageReference; }; }; }\n".utf8))
        // 루트의 **독립** App.xcodeproj(이름만 동일, 멤버 아님): SPM 참조 + lockfile 없음 → 반드시 검사돼 실패해야 한다.
        try fileManager.createDirectory(at: dir.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        fileManager.createFile(atPath: dir.appendingPathComponent("App.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = { X = { isa = XCRemoteSwiftPackageReference; }; }; }\n".utf8))
        let result = try runCLI(["mirror", "check", "--path", dir.path, "--deny-public-host"])
        XCTAssertEqual(result.code, 1, "이름만 같은 독립 프로젝트가 멤버로 오인돼 검사에서 빠지면 안 된다.\n\(result.output)")
        XCTAssertTrue(result.output.contains("App.xcodeproj"), "실패 원인에 독립 프로젝트가 명시돼야 한다.\n\(result.output)")
    }

    /// #76 리뷰 R3-2: mixed/pure Xcode root에 산출물이 **여러 개**면 전부 검사해야 한다 — 첫 매치(정렬상 워크스페이스)
    /// 하나만 보면 두 번째 산출물의 의존성 그래프가 검사에서 빠져 게이트가 우회된다.
    func testMirrorCheckEnumeratesAllXcodeArtifacts() throws {
        let fileManager = FileManager.default
        let dir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-multi-\(UUID().uuidString)")
        // 첫 산출물(App.xcworkspace)은 **유효한 내부-호스트 lockfile**을 갖춰 통과 가능 — 두 번째를 안 보면 전체가 통과해버린다.
        let wsLockDir = dir.appendingPathComponent("App.xcworkspace/xcshareddata/swiftpm")
        try fileManager.createDirectory(at: wsLockDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: dir) }
        fileManager.createFile(atPath: wsLockDir.appendingPathComponent("Package.resolved").path,
                               contents: Data(#"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://git.internal.acme.com/team/nio.git","state":{"revision":"a"}}],"version":3}"#.utf8))
        // 두 번째 산출물(Zed.xcodeproj)은 SPM 참조를 선언했지만 lockfile 없음 → 반드시 검사돼 실패해야 한다.
        try fileManager.createDirectory(at: dir.appendingPathComponent("Zed.xcodeproj"), withIntermediateDirectories: true)
        fileManager.createFile(atPath: dir.appendingPathComponent("Zed.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = { X = { isa = XCRemoteSwiftPackageReference; }; }; }\n".utf8))
        let result = try runCLI(["mirror", "check", "--path", dir.path, "--deny-public-host"])
        XCTAssertEqual(result.code, 1, "두 번째 Xcode 산출물(Zed.xcodeproj)의 미해소 그래프를 검사해야 한다.\n\(result.output)")
        XCTAssertTrue(result.output.contains("Zed.xcodeproj"), "실패 원인에 두 번째 산출물이 명시돼야 한다.\n\(result.output)")
    }

    /// #76 리뷰 R4-1: 표준 워크스페이스-래퍼 레이아웃(App.xcworkspace가 App.xcodeproj를 멤버로 참조)에서 Xcode는
    /// lockfile을 **워크스페이스 아래 하나만** 쓴다 — 멤버 프로젝트에 별도 lockfile을 요구하면 영구 false-fail.
    func testMirrorCheckSkipsWorkspaceMemberProjects() throws {
        let fileManager = FileManager.default
        let dir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-wrap-\(UUID().uuidString)")
        let workspace = dir.appendingPathComponent("App.xcworkspace")
        let wsLock = workspace.appendingPathComponent("xcshareddata/swiftpm")
        try fileManager.createDirectory(at: wsLock, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: dir) }
        fileManager.createFile(atPath: workspace.appendingPathComponent("contents.xcworkspacedata").path, contents: Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Workspace version = "1.0">
           <FileRef location = "group:App.xcodeproj"></FileRef>
        </Workspace>
        """.utf8))
        fileManager.createFile(atPath: wsLock.appendingPathComponent("Package.resolved").path,
                               contents: Data(#"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":"https://git.internal.acme.com/team/nio.git","state":{"revision":"a"}}],"version":3}"#.utf8))
        // 멤버 프로젝트에 SPM 참조가 있어도 lockfile은 워크스페이스 소유 — 별도 요구 금지.
        try fileManager.createDirectory(at: dir.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        fileManager.createFile(atPath: dir.appendingPathComponent("App.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = { X = { isa = XCRemoteSwiftPackageReference; }; }; }\n".utf8))
        let result = try runCLI(["mirror", "check", "--path", dir.path, "--deny-public-host"])
        XCTAssertEqual(result.code, 0, "워크스페이스 멤버 프로젝트에 별도 lockfile을 요구하면 안 된다(래퍼 레이아웃).\n\(result.output)")
    }

    /// #76 리뷰 R4-2: 멤버 프로젝트 전부에 SPM 참조가 없는 워크스페이스는 lockfile이 없는 것이 정상 — 통과.
    /// 멤버에 참조가 생기면 다시 fail-closed.
    func testMirrorCheckExemptsDependencyFreeWorkspace() throws {
        let fileManager = FileManager.default
        let dir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-dfws-\(UUID().uuidString)")
        let workspace = dir.appendingPathComponent("Only.xcworkspace")
        try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: dir) }
        fileManager.createFile(atPath: workspace.appendingPathComponent("contents.xcworkspacedata").path, contents: Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Workspace version = "1.0">
           <FileRef location = "group:App.xcodeproj"></FileRef>
        </Workspace>
        """.utf8))
        try fileManager.createDirectory(at: dir.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        fileManager.createFile(atPath: dir.appendingPathComponent("App.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = {}; }\n".utf8))
        let pass = try runCLI(["mirror", "check", "--path", dir.path, "--deny-public-host"])
        XCTAssertEqual(pass.code, 0, "SPM 참조 없는 워크스페이스는 lockfile 없이 통과해야 한다.\n\(pass.output)")

        fileManager.createFile(atPath: dir.appendingPathComponent("App.xcodeproj/project.pbxproj").path,
                               contents: Data("// !$*UTF8*$!\n{ objects = { X = { isa = XCRemoteSwiftPackageReference; }; }; }\n".utf8))
        let fail = try runCLI(["mirror", "check", "--path", dir.path, "--deny-public-host"])
        XCTAssertEqual(fail.code, 1, "멤버에 SPM 참조가 생기면 워크스페이스 lockfile 필수(fail-closed).\n\(fail.output)")
    }

    /// #76 리뷰 R2-1: 선행 공백이 붙은 credentialed URL(` https://tok@github…`)은 `hasHTTPUserinfo`의 prefix 검사만
    /// 비켜가고 RepositoryURL(내부에서 trim)은 userinfo를 strip해 resolved로 통과시킬 수 있다 — trim 후 검사해
    /// credentialed 위반으로 잡는 회귀 테스트.
    func testMirrorCheckCatchesCredentialedURLWithLeadingWhitespace() throws {
        let fileManager = FileManager.default
        let dir = fileManager.temporaryDirectory.appendingPathComponent("sr-mcheck-trim-\(UUID().uuidString)")
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: dir) }
        fileManager.createFile(atPath: dir.appendingPathComponent("Package.swift").path, contents: Data("// swift-tools-version:6.0\n".utf8))
        let resolved = #"{"pins":[{"identity":"nio","kind":"remoteSourceControl","location":" https://ghp_SECRET@github.com/apple/swift-nio.git","state":{"revision":"a"}}],"version":3}"#
        fileManager.createFile(atPath: dir.appendingPathComponent("Package.resolved").path, contents: Data(resolved.utf8))
        // 미러 맵이 swift-nio를 해소하는 상황 — trim 없이는 credentialed 검사가 비켜가 resolved(통과 0)가 된다.
        let mapPath = dir.appendingPathComponent("map.json").path
        fileManager.createFile(atPath: mapPath, contents: Data(#"{"mappings":[{"repositoryURL":"https://github.com/apple/swift-nio","scope":"apple","name":"swift-nio"}]}"#.utf8))
        let result = try runCLI(["mirror", "check", "--path", dir.path, "--fail-on-registry-miss", "--mirror-map", mapPath])
        XCTAssertEqual(result.code, 1, "선행 공백 credentialed URL이 resolved로 통과하면 안 된다.\n\(result.output)")
        XCTAssertTrue(result.output.contains("credentialed"), "credentialed 위반으로 분류.\n\(result.output)")
        XCTAssertFalse(result.output.contains("ghp_SECRET"), "자격증명은 출력에 노출하지 않는다")
    }

    private func runCLI(_ arguments: [String], home: String? = nil, cwd: String? = nil) throws -> (output: String, code: Int32) {
        let process = Process()
        process.executableURL = Self.productsDirectory.appendingPathComponent("swiftregistry")
        process.arguments = arguments
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if let home {
            var environment = ProcessInfo.processInfo.environment
            environment["HOME"] = home   // 사용자-레벨 ~/.swiftpm 설정에서 테스트를 격리(R4-4).
            process.environment = environment
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    /// 빌드 산출물 디렉터리(`swiftregistry` 바이너리가 있는 곳). XCTest 표준 패턴.
    private static var productsDirectory: URL {
        #if os(macOS)
        for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
            return bundle.bundleURL.deletingLastPathComponent()
        }
        fatalError("빌드 산출물 디렉터리를 찾을 수 없습니다(.xctest 번들 부재).")
        #else
        return Bundle.main.bundleURL
        #endif
    }
}
