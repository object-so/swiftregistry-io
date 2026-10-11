import ArgumentParser
import Dispatch
import Foundation
import RegistryAPI
import RegistryCore

/// 개발자 CLI 명령(doctor/analyze/resolve-test) — 루트 `swiftregistry`가 하위 명령으로 나열한다(`--help`).

/// `swiftregistry doctor` — 레지스트리 구성·경로의 건강 상태를 진단한다(#61). 잘못된 경로, 누락·손상된 registries.json,
/// 레지스트리/scope 미설정, 인증 선언 여부를 보고한다(자격증명 값 미노출). 오류가 있으면 종료 코드 1.
struct Doctor: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "레지스트리 구성·경로의 건강 상태를 진단한다."
    )

    @ArgumentParser.Option(name: [.customLong("path")], help: "진단할 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    @Flag(name: .customLong("check-connection"), help: "JFrog 연결·인증을 네트워크 요청으로 점검한다.")
    var checkConnection = false
    @ArgumentParser.Option(name: .customLong("token-env"), help: "연결 점검 토큰을 읽을 환경변수 이름.")
    var tokenEnv: String?
    @ArgumentParser.Option(name: .customLong("token-host"),
                           help: "토큰을 보낼 호스트(--token-env와 함께 필수). 이 호스트와 일치하는 레지스트리에만 토큰을 싣는다.")
    var tokenHost: String?

    func run() async throws {
        try await execute(fileSystem: FileManagerProjectFileSystem(), io: FileManagerFileSafetyIO(),
                          environment: ProcessInfo.processInfo.environment, check: JFrogConnectionCheck.run, output: { print($0) })
    }

    func execute(fileSystem: ProjectFileSystem, io: FileSafetyIO, environment: [String: String],
                 check: (String, String?) async -> JFrogAuthResult, output: (String) -> Void) async throws {
        var report = RegistryDoctor.diagnose(path: path, fileSystem: fileSystem, io: io)
        var token: String?
        if checkConnection, !report.jfrogURLs.isEmpty, let tokenEnv {
            // registries.json은 내려받은 저장소가 정할 수 있다 — 거기 적힌 URL 전부에 토큰을 보내면 토큰이 유출된다.
            // 그래서 토큰을 받을 호스트를 사용자가 명령행에서 직접 지정하게 한다.
            guard let tokenHost, !tokenHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("--token-env에는 --token-host가 필요합니다(토큰을 보낼 호스트를 직접 지정하세요).")
            }
            guard let value = environment[tokenEnv], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("토큰 환경변수가 비어 있습니다.")
            }
            token = value
        }
        report = await RegistryDoctor.checkConnections(report: report, enabled: checkConnection, token: token,
                                                             tokenHost: tokenHost, check: check)
        for item in report.items {
            output("[\(item.severity.rawValue)] \(item.title)")
            if let detail = item.detail { output("       \(detail)") }
        }
        if report.hasError { throw ExitCode.failure }
    }
}

/// 프로젝트 경로의 분석 대상 위치(들)를 탐지한다 — mixed root(Package.swift + Xcode 산출물)면 SwiftPM·Xcode 둘 다.
/// Package.resolved가 `root/.swiftpm`과 Xcode `xcshareddata/swiftpm` 양쪽에 있을 수 있어 어느 쪽도 놓치지 않는다
/// (#62 F2). `analyze`(충돌 분석)와 `mirror check`(no-github-required 진단, #76)가 공유한다.
func resolvedAnalysisLocations(at path: String, fileSystem: ProjectFileSystem,
                               io: FileSafetyIO) throws -> [(label: String, detection: ProjectDetection)] {
    let detection = try ProjectDetector.detect(at: path, fileSystem: fileSystem)
    // Xcode 산출물은 **전수 열거**한다 — 첫 매치 하나만 보면 같은 root의 두 번째 워크스페이스/프로젝트 그래프가
    // 분석·게이트에서 빠진다(#76 리뷰 R3-2). 산출물이 하나면 기존 라벨("Xcode")을 유지하고, 여럿이면 이름을 붙여
    // 어느 산출물이 실패했는지 출력에서 구분한다.
    func xcodeLocations(_ artifacts: [ProjectDetection]) -> [(label: String, detection: ProjectDetection)] {
        if artifacts.count == 1 { return [("Xcode", artifacts[0])] }
        return artifacts.map { ("Xcode(\((($0.primaryPath ?? $0.root) as NSString).lastPathComponent))", $0) }
    }
    // 워크스페이스가 멤버로 참조하는 프로젝트는 제외한다 — 표준 래퍼 레이아웃(App.xcworkspace + App.xcodeproj)에서
    // lockfile은 워크스페이스가 소유하므로 멤버 프로젝트에 별도 lockfile을 요구하면 영구 false-fail이 된다(#76 리뷰
    // R4-1). 비교는 **정규화한 전체 경로**로 한다 — 이름만 비교하면 중첩 멤버(`Sub/App.xcodeproj`)와 이름만 같은
    // 루트의 독립 프로젝트를 혼동해 독립 그래프가 검사에서 빠진다(R5-2). 멤버십을 읽지 못하면(워크스페이스데이터
    // 부재 등) 제외하지 않는다 — 더 많이 검사하는 방향이 안전.
    func excludingWorkspaceMembers(_ artifacts: [ProjectDetection]) -> [ProjectDetection] {
        func normalize(_ path: String) -> String { URL(fileURLWithPath: path).standardized.path }
        let memberPaths = Set(artifacts.filter { $0.kind == .xcodeWorkspace }.flatMap { workspace -> [String] in
            guard let wsPath = workspace.primaryPath,
                  let members = XcodeWorkspaceMembers.projectLocations(workspacePath: wsPath, io: io) else { return [] }
            return members.map(normalize)
        })
        guard !memberPaths.isEmpty else { return artifacts }
        return artifacts.filter {
            $0.kind != .xcodeProjectOnly || !memberPaths.contains(normalize($0.primaryPath ?? $0.root))
        }
    }
    if detection.kind == .swiftPackage {
        return [("SwiftPM", detection)]
            + xcodeLocations(excludingWorkspaceMembers(ProjectDetector.findXcodeArtifacts(at: detection.root, fileSystem: fileSystem)))
    }
    let artifacts = excludingWorkspaceMembers(ProjectDetector.findXcodeArtifacts(at: path, fileSystem: fileSystem))
    guard !artifacts.isEmpty else { return [("Xcode", detection)] }   // .unknown 등 — 기존 fail-closed 경로 유지.
    return xcodeLocations(artifacts)
}

/// 워크스페이스 `contents.xcworkspacedata`의 FileRef에서 참조된 `.xcodeproj` 위치를 추출한다. 반환 경로는
/// `group:`/`container:` 상대 참조를 워크스페이스 **부모 디렉터리** 기준으로 해석한 것(`absolute:`는 그대로).
/// 워크스페이스데이터를 읽지 못하면 nil — 호출부가 fail-closed(멤버십 불명 = 제외/면제하지 않음)로 판단한다.
/// ponytail: 텍스트 정규식 추출 — group 중첩 상대경로가 부모 기준 해석과 어긋나면 "못 읽는 멤버"로 fail-closed된다.
/// 정밀 해석이 필요해지면 XML 파서로 업그레이드.
enum XcodeWorkspaceMembers {
    static func projectLocations(workspacePath: String, io: FileSafetyIO) -> [String]? {
        let dataPath = (workspacePath as NSString).appendingPathComponent("contents.xcworkspacedata")
        guard let xml = io.readIfExists(dataPath),
              let regex = try? NSRegularExpression(pattern: #"location\s*=\s*"([^"]*)""#) else { return nil }
        let parent = (workspacePath as NSString).deletingLastPathComponent
        return regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: xml) else { return nil }
            var location = String(xml[range])
            if let colon = location.firstIndex(of: ":") { location = String(location[location.index(after: colon)...]) }
            guard !location.isEmpty, location.hasSuffix(".xcodeproj") else { return nil }
            return location.hasPrefix("/") ? location : (parent as NSString).appendingPathComponent(location)
        }
    }
}

/// `swiftregistry analyze` — 해석된 의존성(Package.resolved)에서 Git URL과 registry 식별자 충돌·scope 매핑 위험을
/// 분석한다(#62). **읽기 전용** — 어떤 파일도 변경하지 않는다. 충돌(오류)이 있으면 종료 코드 1.
struct Analyze: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "analyze",
        abstract: "Git URL과 레지스트리 식별자 충돌을 분석한다(읽기 전용)."
    )

    @ArgumentParser.Option(name: [.customLong("path")], help: "분석할 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    func run() throws {
        let fileSystem = FileManagerProjectFileSystem()
        let io = FileManagerFileSafetyIO()

        // 분석할 위치(들). mixed root(Package.swift + Xcode 산출물)는 두 위치를 모두 분석한다(#62 F2 — 공용 헬퍼).
        let locations: [(label: String, detection: ProjectDetection)]
        do {
            locations = try resolvedAnalysisLocations(at: path, fileSystem: fileSystem, io: io)
        } catch {
            FileHandle.standardError.write(Data("프로젝트 경로를 분석할 수 없습니다: \(error)\n".utf8))
            throw ExitCode.failure
        }

        // SwiftPM은 프로젝트-로컬과 **사용자-레벨**(~/.swiftpm/configuration/registries.json) registries를 병합(로컬 우선)해
        // resolve한다 — scope 매핑 점검이 사용자-레벨 기본/매핑을 놓치지 않도록 사용자 설정을 한 번 읽어 각 위치에 병합한다(#62 R3).
        // SwiftPM과 동일하게 **`$HOME`을 우선** 존중한다(CI·컨테이너·테스트의 HOME override 반영) — `NSHomeDirectory()`는
        // 플랫폼에 따라 override를 무시하고 로그인 홈(getpwuid)을 돌려줄 수 있어 엉뚱한 사용자 config를 읽게 된다(R6).
        let homeDirectory = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        let userRegistriesPath = (homeDirectory as NSString).appendingPathComponent(".swiftpm/configuration/registries.json")
        let userRegistries: RegistriesConfiguration?
        if let userText = io.readIfExists(userRegistriesPath) {
            if let parsed = try? RegistriesConfiguration.parse(Data(userText.utf8)) {
                userRegistries = parsed
            } else {
                userRegistries = nil   // 로컬과 동일하게 손상은 조용히 무시하지 않고 경고로 surface(R4-1).
                print("[경고] 사용자-레벨 registries.json을 파싱하지 못했습니다(\(userRegistriesPath)) — 사용자-레벨 scope 매핑 점검을 건너뜁니다. `swiftregistry doctor`로 확인하세요.")
            }
        } else {
            userRegistries = nil
        }

        var checkedPaths: [String] = []
        var analyzedAny = false
        var anyConflict = false
        for location in locations {
            let resolvedPath = Self.packageResolvedPath(for: location.detection)
            checkedPaths.append(resolvedPath)
            guard let resolvedText = io.readIfExists(resolvedPath) else { continue }   // 그 위치에 Package.resolved 없으면 건너뜀
            let prefix = locations.count > 1 ? "[\(location.label)] " : ""
            let pins: [ResolvedPin]
            do {
                pins = try PackageResolved.parse(Data(resolvedText.utf8))
            } catch {
                FileHandle.standardError.write(Data("\(prefix)Package.resolved를 파싱하지 못했습니다(\(resolvedPath)): \(error)\n".utf8))
                throw ExitCode.failure
            }
            analyzedAny = true

            // registries.json은 선택 — 로컬의 **없음**과 **손상(파싱 실패)**을 구분한다. 손상이면 조용히 무시하지 않고
            // 경고로 surface한다(SwiftPM이 로드 못 하는 config인데 [OK]로 오인되지 않도록 — `doctor`로 정밀 진단 안내).
            // 로컬을 사용자-레벨에 병합(로컬 우선)해 scope 매핑 점검에 쓴다.
            let registriesPath = RegistryDoctor.configurationPath(for: location.detection)
            let localExists = io.exists(registriesPath)
            var localRegistries: RegistriesConfiguration?
            if let registriesText = io.readIfExists(registriesPath) {
                if let parsed = try? RegistriesConfiguration.parse(Data(registriesText.utf8)) {
                    localRegistries = parsed
                } else {
                    print("\(prefix)[경고] registries.json을 파싱하지 못했습니다(\(registriesPath)) — 로컬 scope 매핑 점검을 건너뜁니다. `swiftregistry doctor`로 확인하세요.")
                }
            } else if localExists {
                // 존재하지만 읽을 수 없음(권한·디렉터리) — 부재로 오인하지 않고 경고로 surface(doctor와 동일, R5-3).
                print("\(prefix)[경고] registries.json을 읽을 수 없습니다(\(registriesPath)) — 권한 또는 파일 형식(디렉터리)을 확인하세요. 로컬 scope 매핑 점검을 건너뜁니다.")
            }
            let registries = RegistriesConfiguration.merged(localRegistries, over: userRegistries)
            // 로컬 파일이 아예 없고(읽기불가/손상 아님) 사용자 설정도 없을 때만 "없음" 안내(읽기불가·손상은 이미 경고함).
            if registries == nil, !localExists {
                print("\(prefix)[정보] registries.json이 없습니다(로컬 \(registriesPath), 사용자 \(userRegistriesPath)) — scope 매핑 점검은 생략하고 충돌만 분석합니다.")
            }

            let report = ConflictAnalyzer.analyze(pins: pins, registries: registries)
            if report.findings.isEmpty {
                print("\(prefix)[OK] Git URL ↔ registry 식별자 충돌이 발견되지 않았습니다(pin \(pins.count)개 분석).")
            } else {
                for finding in report.findings {
                    print("\(prefix)[\(finding.severity.rawValue)] \(finding.package)")
                    print("\(prefix)       \(finding.summary)")
                    if let recommendation = finding.recommendation { print("\(prefix)       → \(recommendation)") }
                }
            }
            if report.hasConflict { anyConflict = true }
        }

        if !analyzedAny {
            FileHandle.standardError.write(Data("Package.resolved를 찾을 수 없습니다(\(checkedPaths.joined(separator: ", "))) — 먼저 의존성을 해석(resolve)하세요.\n".utf8))
            throw ExitCode.failure
        }
        if anyConflict {
            throw ExitCode.failure   // 충돌(오류)이 있으면 비-제로 종료(CI 게이트로 사용 가능)
        }
    }

    /// 프로젝트 종류에 맞는 Package.resolved 경로. SwiftPM은 `<root>/Package.resolved`, Xcode는
    /// `<artifact>/[project.xcworkspace/]xcshareddata/swiftpm/Package.resolved`(레지스트리 설정과 동일 베이스, 파일만 다름).
    static func packageResolvedPath(for detection: ProjectDetection) -> String {
        switch detection.kind {
        case .swiftPackage, .unknown:
            return (detection.root as NSString).appendingPathComponent("Package.resolved")
        case .xcodeWorkspace:
            let base = detection.primaryPath ?? detection.root
            return (base as NSString).appendingPathComponent("xcshareddata/swiftpm/Package.resolved")
        case .xcodeProjectOnly:
            let base = detection.primaryPath ?? detection.root
            return (base as NSString).appendingPathComponent("project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        }
    }
}

/// `swiftregistry resolve-test` — 생성한 설정으로 의존성 resolve가 실제로 성공하는지 검증한다(#63). 프로젝트 종류에 따라
/// `swift package resolve` 또는 `xcodebuild -resolvePackageDependencies`를 실행하고 결과를 요약한다(자격증명 마스킹).
/// resolve 실패면 종료 코드 1, 도구 미설치·종류 불명은 건너뜀(종료 코드 0).
struct ResolveTest: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "resolve-test",
        abstract: "의존성 resolution을 실제로 실행해 검증한다."
    )

    @ArgumentParser.Option(name: [.customLong("path")], help: "검증할 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    @ArgumentParser.Option(name: [.customLong("timeout")], help: "resolve 타임아웃(초, 기본 300).")
    var timeout: Double = 300

    func run() throws {
        let fileSystem = FileManagerProjectFileSystem()
        // R1-1: 상대 `--path`를 절대경로로 정규화 — 자식 프로세스 cwd 변경 시 `--package-path`/Xcode 산출물 인자가 이중
        // 해석(`Examples/App/Examples/App`)되어 실패하는 것을 막는다.
        let absolutePath = URL(fileURLWithPath: path).path
        // R1-2: mixed root(Package.swift + Xcode 산출물)는 두 위치를 모두 검증한다 — analyze/mirror check와 **동일 헬퍼**로
        // 위치 탐지 규칙을 일원화한다(#62 F2 · #76 리뷰 F5 — 규칙이 세 곳으로 갈라지지 않도록).
        let locations: [(label: String, detection: ProjectDetection)]
        do {
            locations = try resolvedAnalysisLocations(at: absolutePath, fileSystem: fileSystem, io: FileManagerFileSafetyIO())
        } catch {
            FileHandle.standardError.write(Data("프로젝트 경로를 검증할 수 없습니다: \(error)\n".utf8))
            throw ExitCode.failure
        }

        let runner = FoundationResolveRunner(timeout: timeout)
        var anyFailed = false
        for location in locations {
            let prefix = locations.count > 1 ? "[\(location.label)] " : ""
            // R1-4: 위치별 격리 scratch로 clean resolve(기존 .build·공유 캐시 무시) — 설정한 레지스트리를 실제로 접촉하는지 검증.
            let scratch = (NSTemporaryDirectory() as NSString).appendingPathComponent("sr-resolve-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(atPath: scratch) }
            let report = ResolveCheck.run(detection: location.detection, runner: runner, scratchPath: scratch)
            let label: String
            switch report.outcome {
            case .success: label = "성공"
            case .failure: label = "실패"
            case .skipped: label = "건너뜀"
            }
            print("\(prefix)[\(label)] \(report.commandDescription)")
            print("\(prefix)\(report.summary)")
            if report.failed { anyFailed = true }
        }
        if anyFailed { throw ExitCode.failure }
    }
}

/// Foundation `Process`로 resolve 명령을 실행하는 실제 러너(#63). PATH 탐색은 `/usr/bin/env`에 위임하고(미설치면 env가
/// 종료 코드 127), 타임아웃 시 프로세스를 종료한다. 출력(stdout+stderr)을 합쳐 돌려준다.
struct FoundationResolveRunner: ResolveProcessRunner {
    let timeout: Double

    /// 출력 누적 + 프로세스를 @Sendable 클로저에 안전히 넘기기 위한 박스.
    private final class OutputBox: @unchecked Sendable {
        var data = Data()
    }

    func run(_ command: ResolveCommand) throws -> ProcessExecution {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command.executable] + command.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: command.directory)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        // 프로세스 종료 신호.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            throw ProcessRunError.notFound(command.executable)
        }

        // 출력은 **백그라운드**에서 EOF까지 읽는다 — 타임아웃 시 메인 흐름이 read를 기다리지 않고 즉시 반환하도록(자식
        // 프로세스(git/ssh 등)가 파이프를 잡고 있어도 --timeout을 넘겨 블록되지 않게; R2-2).
        let box = OutputBox()
        let readDone = DispatchSemaphore(value: 0)
        let handle = pipe.fileHandleForReading
        DispatchQueue.global().async {
            box.data = handle.readDataToEndOfFile()
            readDone.signal()
        }

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()                          // 상위 프로세스에 SIGTERM(자식 정리 위임)
            _ = readDone.wait(timeout: .now() + 2)       // read가 곧 풀리면 수거, 아니면 무시(블록 금지)
            throw ProcessRunError.timedOut
        }

        // 정상 종료 — 프로세스가 끝났으니 파이프 EOF도 곧 온다(짧게 대기).
        _ = readDone.wait(timeout: .now() + 5)
        let exitCode = process.terminationStatus
        if exitCode == 127 { throw ProcessRunError.notFound(command.executable) }   // env: command not found
        return ProcessExecution(exitCode: exitCode, output: String(decoding: box.data, as: UTF8.self))
    }
}
