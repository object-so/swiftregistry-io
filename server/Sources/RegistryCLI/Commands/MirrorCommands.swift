import ArgumentParser
import Foundation
import RegistryCore

/// `swiftregistry mirror` — SwiftPM 의존성 미러(`mirrors.json`)를 구성·점검하는 명령군(#75). 실제 계획·병합·백업·
/// 정규화 로직은 ``RegistryCore``(``MirrorSetup``)에 두고, 여기서는 ArgumentParser 배선과 dry-run/diff 출력만 한다.
struct MirrorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mirror",
        abstract: "SwiftPM 의존성 미러(mirrors.json)를 구성·점검한다(add·import·doctor·check).",
        subcommands: [MirrorAdd.self, MirrorImport.self, MirrorDoctor.self, MirrorCheck.self]
    )
}

/// `swiftregistry mirror check` — 해석된 의존성(Package.resolved)이 **공개 소스 호스트**(github.com 등)에 의존하는지
/// 진단하는 **읽기 전용** CI 게이트(#76). 판정은 ``MirrorDiagnostics``(#72) 재사용, 여기서는 플래그·종료 코드·출력만 정한다.
/// 위반이 있으면 종료 코드 1. `--json`으로 기계 판독 출력.
///  - `--deny-public-host`: 공개 호스트 의존(미러 해소 여부 무관)을 전부 위반으로 본다.
///  - `--fail-on-registry-miss`: 공개 호스트인데 미러로 해소되지 않는 의존(`--mirror-map`의 매핑에 없음)만 위반.
struct MirrorCheck: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Package.resolved 의존성이 공개 호스트에 의존하는지 진단한다(no-github-required CI 게이트, 위반 시 종료 코드 1).")

    @ArgumentParser.Option(name: .customLong("path"), help: "대상 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    @ArgumentParser.Flag(name: .customLong("deny-public-host"), help: "공개 호스트(github.com 등) 의존을 전부 위반으로 본다.")
    var denyPublicHost: Bool = false

    @ArgumentParser.Flag(name: .customLong("fail-on-registry-miss"), help: "미러로 해소되지 않는 공개 호스트 의존만 위반으로 본다.")
    var failOnRegistryMiss: Bool = false

    @ArgumentParser.Option(name: .customLong("mirror-map"), help: "미러 매핑 JSON 파일(--fail-on-registry-miss 해소에 사용).")
    var mirrorMapPath: String?

    @ArgumentParser.Flag(name: .customLong("json"), help: "기계 판독용 JSON으로 출력한다.")
    var jsonOutput: Bool = false

    /// 기계 판독 출력용 진단 항목(안정 계약). `status`는 **#72 계약 값만** 담는다(`not_public`/`resolved`/
    /// `registry_miss`) — 평가 자체가 불가능한 pin(자격증명·파싱 불가)은 status를 생략하고 `reason`
    /// (`credentialed`/`unparseable`)이 원인을 담는다. 계약 외 값을 status에 싣지 않는다(#76 리뷰 R4-3 —
    /// #72 enum으로 디코드하는 자동화가 위반 보고 시점에 깨지지 않게).
    private struct Item: Encodable {
        let location: String
        let repositoryURL: String
        let status: String?
        let reason: String?
        let resolvedScope: String?
        let resolvedName: String?
        let isViolation: Bool
    }

    /// 이 위치에 SwiftPM 패키지 의존성 **선언이 전혀 없음을 증명**할 수 있는가 — lockfile 부재 예외 판별(#76 리뷰 R2-3).
    /// 의존성이 없으면 SwiftPM은 Package.resolved를 만들지 않으므로 부재가 정상이다. 판별은 fail-closed: 읽기 실패·판별
    /// 불가(워크스페이스는 멤버 프로젝트 열거가 필요)·미지 종류는 전부 false(=lockfile 요구 유지).
    /// ponytail: 텍스트 마커 스캔(`.package(`/`SwiftPackageReference`) — 주석 속 마커나 로컬 path 전용 의존은 과잉
    /// 요구(fail-closed 방향)로 남는다. 정밀 판별이 필요해지면 `swift package dump-package` 파싱으로 업그레이드.
    static func provablyDependencyFree(_ detection: ProjectDetection, io: FileSafetyIO) -> Bool {
        switch detection.kind {
        case .swiftPackage:
            var visited = Set<String>()
            return Self.manifestProvesNoRemoteDependencies(root: detection.root, io: io, visited: &visited, depth: 0)
        case .xcodeProjectOnly:
            let pbxproj = ((detection.primaryPath ?? detection.root) as NSString).appendingPathComponent("project.pbxproj")
            guard let text = io.readIfExists(pbxproj) else { return false }
            // XCRemote/XCLocalSwiftPackageReference 공통 마커 — 원격·로컬 SPM 참조 모두 lockfile 요구를 유지한다.
            return !text.contains("SwiftPackageReference")
        case .xcodeWorkspace:
            // 워크스페이스는 **멤버 프로젝트 전부**의 pbxproj를 읽어 SPM 참조가 없음을 증명해야 dep-free다(#76 리뷰
            // R4-2 — 참조가 없으면 Xcode는 워크스페이스 lockfile을 쓰지 않으므로 부재가 정상). 워크스페이스데이터나
            // 멤버 pbxproj를 하나라도 읽지 못하면 false(fail-closed — lockfile 요구 유지).
            let workspacePath = detection.primaryPath ?? detection.root
            guard let members = XcodeWorkspaceMembers.projectLocations(workspacePath: workspacePath, io: io) else { return false }
            for member in members {
                let pbxproj = (member as NSString).appendingPathComponent("project.pbxproj")
                guard let text = io.readIfExists(pbxproj), !text.contains("SwiftPackageReference") else { return false }
            }
            return true
        case .unknown:
            return false
        }
    }

    /// manifest(와 로컬 path 의존들의 manifest, **재귀**)에 원격/레지스트리 의존 선언이 전혀 없음을 증명한다(#76 리뷰
    /// R5-1 — 로컬 path 전용 의존도 SwiftPM은 lockfile을 만들지 않으므로 부재가 정상이나, 로컬 의존의 **전이 원격
    /// 의존**이 있으면 lockfile이 필요하다). `.package(` 선언마다 분류: `path:` → 로컬(대상 manifest 재귀 — 로컬이라
    /// 항상 읽을 수 있다) / `url:`·`id:` → 원격/레지스트리(false) / 그 외(변수 간접 등 판별 불가) → false(fail-closed).
    /// 읽기 실패·과깊이도 false. 순환은 방문 집합으로 종료(재방문 노드의 선언은 자기 프레임에서 이미 검사됨).
    static func manifestProvesNoRemoteDependencies(root: String, io: FileSafetyIO, visited: inout Set<String>, depth: Int) -> Bool {
        guard depth <= 8 else { return false }
        let normalizedRoot = URL(fileURLWithPath: root).standardized.path
        guard visited.insert(normalizedRoot).inserted else { return true }
        guard let text = io.readIfExists((normalizedRoot as NSString).appendingPathComponent("Package.swift")),
              let declRegex = try? NSRegularExpression(pattern: #"\.package\s*\("#),
              let localRegex = try? NSRegularExpression(pattern: #"\A\.package\s*\(\s*(?:name\s*:\s*"[^"]*"\s*,\s*)?path\s*:\s*"([^"]*)""#),
              let remoteRegex = try? NSRegularExpression(pattern: #"\A\.package\s*\(\s*[^)]{0,300}?\b(?:url|id)\s*:"#) else { return false }
        let ns = text as NSString
        for match in declRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // 선언 인자 창(선언 시작부터 최대 400자)으로 인자 형태를 분류한다.
            let window = ns.substring(with: NSRange(location: match.range.location,
                                                    length: min(400, ns.length - match.range.location)))
            let windowRange = NSRange(location: 0, length: (window as NSString).length)
            if let local = localRegex.firstMatch(in: window, range: windowRange),
               let valueRange = Range(local.range(at: 1), in: window) {
                let value = String(window[valueRange])
                let target = value.hasPrefix("/") ? value : (normalizedRoot as NSString).appendingPathComponent(value)
                guard Self.manifestProvesNoRemoteDependencies(root: target, io: io, visited: &visited, depth: depth + 1) else {
                    return false
                }
            } else if remoteRegex.firstMatch(in: window, range: windowRange) != nil {
                return false
            } else {
                return false   // 판별 불가한 선언 형태 — fail-closed(lockfile 요구 유지).
            }
        }
        return true
    }

    /// http/https/git URL의 authority(`://` 뒤 첫 `/` 이전)에 userinfo(`@`)가 있는가 — 토큰 벡터. git 프로토콜은
    /// 인증 채널이 없어 userinfo 자체가 비정상이다(#76 리뷰 R5-3 — RepositoryURL이 user-only를 strip해 resolved로
    /// 통과시키는 것 차단). ssh `git@host:path`(scheme 없음)·`ssh://` 형만 사용자명이 관례(인증은 키)라 제외한다(G4).
    static func hasCredentialUserinfo(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("git://"),
              let range = raw.range(of: "://") else { return false }
        return raw[range.upperBound...].prefix { $0 != "/" }.contains("@")
    }

    func run() throws {
        guard denyPublicHost || failOnRegistryMiss else {
            FileHandle.standardError.write(Data("--deny-public-host 또는 --fail-on-registry-miss 중 하나 이상을 지정하세요.\n".utf8))
            throw ExitCode.failure
        }
        let fileSystem = FileManagerProjectFileSystem()
        let io = FileManagerFileSafetyIO()

        // 미러 매핑(옵션) — --fail-on-registry-miss 해소에 사용. 없으면 빈 맵(모든 공개 호스트가 registryMiss).
        var map = MirrorMap()
        if let mirrorMapPath {
            // 원본 바이트로 읽는다 — 손실 UTF-8 디코딩(잘못된 바이트→U+FFFD)이 매핑 URL을 조용히 변형하지 않도록
            // (MirrorImport와 동일 규약, #75 R11). JSONDecoder가 잘못된 UTF-8/JSON을 거부한다.
            guard let bytes = io.readBytesIfExists(mirrorMapPath) else {
                FileHandle.standardError.write(Data("미러 매핑 파일을 읽을 수 없습니다: \(mirrorMapPath)\n".utf8))
                throw ExitCode.failure
            }
            do { map = try MirrorMapFile.parse(bytes) }
            catch {
                FileHandle.standardError.write(Data("미러 매핑 파일 형식이 유효하지 않습니다: \(mirrorMapPath)\n".utf8))
                throw ExitCode.failure
            }
        }

        let locations: [(label: String, detection: ProjectDetection)]
        do { locations = try resolvedAnalysisLocations(at: path, fileSystem: fileSystem, io: io) }
        catch {
            FileHandle.standardError.write(Data("프로젝트 경로를 분석할 수 없습니다: \(error)\n".utf8))
            throw ExitCode.failure
        }

        var items: [Item] = []
        var seenURLs = Set<String>()   // mixed-root(SwiftPM+Xcode)에서 동일 의존이 두 번 계수되지 않도록(정규 URL 기준, #76 리뷰 F3).
        for location in locations {
            let resolvedPath = Analyze.packageResolvedPath(for: location.detection)
            // **발견된 위치는 모두 검증 대상.** mixed root의 SwiftPM/Xcode 중 하나라도 Package.resolved가 없으면 그 그래프를
            // 확인 못 하므로 게이트를 통과시키지 않는다(uncommitted lockfile로 우회 방지, #76 리뷰 G1/F1). 단, 의존성
            // **선언이 전혀 없는** 위치는 SwiftPM이 lockfile을 만들지 않으므로(실증: dep-free `swift package resolve`는
            // Package.resolved 미생성) 부재가 정상이다 — 선언 없음이 증명될 때만 제외한다(#76 리뷰 R2-3).
            guard let bytes = io.readBytesIfExists(resolvedPath) else {
                if Self.provablyDependencyFree(location.detection, io: io) {
                    FileHandle.standardError.write(Data(
                        "[\(location.label)] Package.resolved 없음 — 패키지 의존성 선언이 없어(dep-free) 검사에서 제외합니다.\n".utf8))
                    continue
                }
                FileHandle.standardError.write(Data(
                    "[\(location.label)] Package.resolved를 찾을 수 없습니다(\(resolvedPath)) — `swift package resolve`로 해소·커밋한 뒤 다시 실행하세요. 검증하지 못한 의존성 그래프가 있어 게이트를 통과시키지 않습니다.\n".utf8))
                throw ExitCode.failure
            }
            let pins: [ResolvedPin]
            do { pins = try PackageResolved.parse(bytes) }
            catch {
                FileHandle.standardError.write(Data("[\(location.label)] Package.resolved를 파싱하지 못했습니다(\(resolvedPath)): \(error)\n".utf8))
                throw ExitCode.failure
            }
            // 원격 소스 컨트롤 의존만 진단 대상(레지스트리/로컬 pin 제외).
            for pin in pins where pin.kind == .remoteSourceControl {
                guard let rawPinLocation = pin.location else { continue }   // remoteSourceControl은 파서가 location을 보장하나 방어.
                // credentialed 검사와 RepositoryURL이 **같은 문자열**을 보도록 trim을 선행한다 — RepositoryURL은 내부에서
                // trim하므로, 여기서 안 하면 ` https://tok@host`(선행 공백)가 prefix 검사만 비켜가 resolved로 통과한다(#76 리뷰 R2-1).
                let rawLocation = rawPinLocation.trimmingCharacters(in: .whitespacesAndNewlines)
                // **http(s)/git userinfo(토큰)를 canonicalize 전에 거부한다** — RepositoryURL은 user-only userinfo(`tok@host`)를
                // 조용히 strip해 `resolved`로 통과시킬 수 있어, 자격증명이 든 URL이 Package.resolved에 남는다(#76 리뷰 G4·R5-3).
                if Self.hasCredentialUserinfo(rawLocation) {
                    items.append(Item(location: location.label,
                                      repositoryURL: "(자격증명이 포함된 의존성 URL — pin: \(pin.identity))",
                                      status: nil, reason: "credentialed", resolvedScope: nil, resolvedName: nil, isViolation: true))
                    continue
                }
                guard let url = try? RepositoryURL(rawLocation) else {
                    // **파싱 불가한 원격 의존 = 검증 불가 → fail-closed(위반).** 자격증명 URL(`tok@github`)·비정상 URL이
                    // 조용히 게이트를 우회하지 않게 한다(#76 리뷰 F2). URL 원문은 담지 않는다(자격증명 벡터) — pin 식별자만.
                    items.append(Item(location: location.label,
                                      repositoryURL: "(파싱할 수 없는 의존성 URL — pin: \(pin.identity))",
                                      status: nil, reason: "unparseable", resolvedScope: nil, resolvedName: nil, isViolation: true))
                    continue
                }
                guard seenURLs.insert(url.canonical).inserted else { continue }   // mixed-root 중복 제거(F3).
                let diagnosis = MirrorDiagnostics.evaluate(dependencies: [url], map: map)[0]
                let violation = (denyPublicHost && diagnosis.status != .notPublic)
                    || (failOnRegistryMiss && diagnosis.status == .registryMiss)
                items.append(Item(location: location.label,
                                  repositoryURL: url.canonical,
                                  status: diagnosis.status.rawValue,
                                  reason: nil,
                                  resolvedScope: diagnosis.resolvedScope?.value,
                                  resolvedName: diagnosis.resolvedName?.value,
                                  isViolation: violation))
            }
        }

        // (발견된 위치의 lockfile은 위 루프에서 필수로 읽고 — 없으면 throw — dep-free 증명 위치만 제외되므로 여기 도달하면 검증 완료.)
        let violations = items.filter(\.isViolation)
        if jsonOutput {
            struct Report: Encodable { let passed: Bool; let violationCount: Int; let items: [Item] }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let report = Report(passed: violations.isEmpty, violationCount: violations.count, items: items)
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
        } else {
            for item in items {
                let mark = item.isViolation ? "위반" : "OK"
                let resolved = item.resolvedScope.map { "\($0).\(item.resolvedName ?? "")" }
                // 평가된 pin은 #72 status, 평가 불가 pin은 reason(credentialed/unparseable)을 표시한다(R4-3).
                print("[\(mark)] \(item.repositoryURL) — \(item.status ?? item.reason ?? "?")\(resolved.map { " → \($0)" } ?? "")")
            }
            print(violations.isEmpty
                  ? "통과: 공개 호스트 위반 없음(의존성 \(items.count)개 검사)."
                  : "실패: 위반 \(violations.count)건 / 의존성 \(items.count)개.")
        }
        if !violations.isEmpty { throw ExitCode.failure }
    }
}

/// `swiftregistry mirror add` — 원격 URL/식별자(`--original`)를 레지스트리/내부 미러(`--mirror`)로 매핑해 mirrors.json에
/// **비파괴 upsert**한다(다른 매핑·미지 키 보존, 백업+원자적 쓰기). `--dry-run`은 diff만 출력하고 디스크를 바꾸지 않는다.
struct MirrorAdd: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "add", abstract: "원격→레지스트리 미러 매핑을 추가한다.")

    @ArgumentParser.Option(name: .customLong("path"), help: "대상 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    @ArgumentParser.Flag(name: .customLong("xcode"), help: "Xcode 프로젝트로 취급해 xcshareddata의 설정에 쓴다(Package.swift가 함께 있어도).")
    var xcode: Bool = false

    @ArgumentParser.Option(name: .customLong("original"), help: "원격 URL/식별자(예: https://github.com/apple/swift-nio).")
    var original: String

    @ArgumentParser.Option(name: .customLong("mirror"), help: "레지스트리/내부 미러 URL 또는 패키지 식별자.")
    var mirror: String

    @ArgumentParser.Flag(name: .customLong("dry-run"), help: "변경을 적용하지 않고 계획만 출력한다.")
    var dryRun: Bool = false

    func run() throws {
        let io = FileManagerFileSafetyIO()
        // SwiftPM처럼 Package.swift를 상향 탐색해 패키지 루트를 찾는다 — 하위 디렉터리에서 실행해도 루트의 mirrors.json을 쓴다.
        let mirrorsPath = try MirrorRunner.mirrorsPath(for: path, xcode: xcode, io: io)
        let plan: FileWritePlan
        do {
            plan = try MirrorSetup.planAdd(original: original, mirror: mirror, path: mirrorsPath, now: Date(), io: io)
        } catch {
            // 원본 오류/URL을 verbatim 출력하지 않는다(사용자 입력에 토큰이 섞였을 수 있음 — Login.swift 규약).
            // 원인(파일 안전/심링크 vs 엔드포인트·JSON)은 MirrorRunner가 구분한다.
            FileHandle.standardError.write(Data((MirrorRunner.failureMessage(error) + "\n").utf8))
            throw ExitCode.failure
        }
        MirrorRunner.report(plan, dryRun: dryRun, path: mirrorsPath)
        if dryRun { return }
        try FileSafety.apply(plan, io: io)
        print("완료: \(plan.path)")
    }
}

/// `swiftregistry mirror import` — 소스 `mirrors.json`(예: 사용자·조직 표준 설정)의 매핑을 대상 프로젝트로 **비파괴
/// 병합**한다(대상의 다른 매핑·미지 키 보존, 백업+원자적 쓰기). `--dry-run`은 diff만 출력한다.
struct MirrorImport: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "import", abstract: "소스 mirrors.json의 매핑을 대상으로 병합한다.")

    @ArgumentParser.Option(name: .customLong("path"), help: "대상 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    @ArgumentParser.Flag(name: .customLong("xcode"), help: "Xcode 프로젝트로 취급해 xcshareddata의 설정에 쓴다(Package.swift가 함께 있어도).")
    var xcode: Bool = false

    @ArgumentParser.Option(name: .customLong("from"), help: "가져올 소스 mirrors.json 경로.")
    var from: String

    @ArgumentParser.Flag(name: .customLong("dry-run"), help: "변경을 적용하지 않고 계획만 출력한다.")
    var dryRun: Bool = false

    func run() throws {
        let io = FileManagerFileSafetyIO()
        // 원본 바이트로 읽어 UTF-8 유효성을 먼저 검증한다 — 손실 디코딩(U+FFFD 치환)이 잘못된 바이트를
        // 삼켜 잘못된 URL을 가져오는 것을 막는다(SwiftPM은 잘못된 UTF-8을 거부, #75 Codex 리뷰 R2).
        guard let sourceBytes = io.readBytesIfExists(from) else {
            FileHandle.standardError.write(Data("소스 mirrors.json을 읽을 수 없습니다: \(from)\n".utf8))
            throw ExitCode.failure
        }
        guard let sourceJSON = String(bytes: sourceBytes, encoding: .utf8) else {
            FileHandle.standardError.write(Data("소스 mirrors.json이 유효한 UTF-8이 아닙니다(SwiftPM이 거부): \(from)\n".utf8))
            throw ExitCode.failure
        }
        // SwiftPM처럼 Package.swift를 상향 탐색해 패키지 루트를 찾는다 — 하위 디렉터리에서 실행해도 루트의 mirrors.json을 쓴다.
        let mirrorsPath = try MirrorRunner.mirrorsPath(for: path, xcode: xcode, io: io)
        let plan: FileWritePlan
        do {
            plan = try MirrorSetup.planImport(fromContents: sourceJSON, path: mirrorsPath, now: Date(), io: io)
        } catch {
            // 소스/대상의 원본 내용(토큰 벡터)을 verbatim 출력하지 않는다. 원인은 MirrorRunner가 구분한다.
            FileHandle.standardError.write(Data((MirrorRunner.failureMessage(error) + "\n").utf8))
            throw ExitCode.failure
        }
        // 소스의 형식 불량 항목(original/mirror 문자열 누락)은 병합되지 않으므로 조용히 넘기지 말고 경고한다.
        let dropped = MirrorSetup.droppedEntryCount(inSource: sourceJSON)
        if dropped > 0 {
            FileHandle.standardError.write(Data("경고: 소스의 형식 불량 매핑 \(dropped)건을 건너뜁니다(original/mirror 문자열 누락).\n".utf8))
        }
        MirrorRunner.report(plan, dryRun: dryRun, path: mirrorsPath)
        if dryRun { return }
        try FileSafety.apply(plan, io: io)
        // 유효 매핑이 없어 실제 변경이 없으면 "완료"로 오인시키지 않는다(#75 Codex 리뷰).
        print(plan.action == .unchanged ? "변경 없음: 가져올 유효 매핑이 없거나 이미 반영됨(\(plan.path))." : "완료: \(plan.path)")
    }
}

/// `swiftregistry mirror doctor` — 대상 `mirrors.json`을 **읽기 전용**으로 점검한다(파싱·엔드포인트 형식/자격증명·중복).
/// 문제가 있으면 종료 코드 1(CI 게이트용). 엔드포인트 값은 출력하지 않는다(자격증명 미유출).
struct MirrorDoctor: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "doctor", abstract: "mirrors.json을 읽기 전용으로 점검한다.")

    @ArgumentParser.Option(name: .customLong("path"), help: "대상 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    @ArgumentParser.Flag(name: .customLong("xcode"), help: "Xcode 프로젝트로 취급해 xcshareddata의 설정에 쓴다(Package.swift가 함께 있어도).")
    var xcode: Bool = false

    func run() throws {
        let io = FileManagerFileSafetyIO()
        // SwiftPM처럼 Package.swift를 상향 탐색해 패키지 루트를 찾는다 — 하위 디렉터리에서 실행해도 루트의 mirrors.json을 쓴다.
        let mirrorsPath = try MirrorRunner.mirrorsPath(for: path, xcode: xcode, io: io)
        let report = MirrorSetup.doctor(path: mirrorsPath, io: io)
        switch report.status {
        case .missing:
            print("mirrors.json 없음(미러 미설정): \(mirrorsPath)")
        case .ok:
            print("정상: 매핑 \(report.mappingCount)개, 문제 없음(\(mirrorsPath)).")
        case .unreadable, .invalidJSON, .hasIssues:
            print("문제 발견(\(mirrorsPath)): 매핑 \(report.mappingCount)개")
            for issue in report.issues { print("  - \(issue)") }
        }
        if !report.isHealthy { throw ExitCode.failure }
    }
}

/// mirror 계열 공통 출력: dry-run이면 요약·diff만, 아니면 호출부가 ``FileSafety/apply(_:io:)``로 적용한다.
enum MirrorRunner {
    /// `--path`(입력)를 근거로 mirrors.json 대상 경로를 정한다. `xcode`가 참이면 **명시 Xcode 모드**로 Xcode 산출물을
    /// 찾아(`findXcodeArtifact` — Package.swift가 함께 있는 mixed root도 처리) `xcshareddata/swiftpm/configuration`에,
    /// 아니면 SwiftPM 패키지 루트(`Package.swift` 상향 탐색)의 `.swiftpm/configuration`에 둔다. `setup`/`setup xcode`와
    /// 동일 규약이다(#75 Codex 리뷰 R5·R6). 경로 자체가 잘못되면(존재하지 않음·프로젝트 아님) 조용히 fallback하지 않고
    /// ``ProjectDetectionError``를 표면화한다(오타 경로에 엉뚱한 파일을 만들지 않도록 — R6).
    static func mirrorsPath(for input: String, xcode: Bool, io: FileSafetyIO) throws -> String {
        // 상대 경로(`.`·`..`·`../Sibling`·`server/..`)를 **cwd에 명시적으로 앵커링한 뒤** 정규화한다 — `URL(fileURLWithPath:)`
        // 의 상대 URL 표준화가 cwd 앵커링 전에 `..`를 접어 `../Sibling`을 `<cwd>/Sibling`으로, `server/..`를 `/`로 잘못
        // 만드는 것을 피한다(#75 Codex 리뷰 R12·R11). standardized는 심링크를 따라가지 않는다.
        let absoluteInput = (input as NSString).isAbsolutePath
            ? input
            : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(input)
        let input = URL(fileURLWithPath: absoluteInput).standardized.path
        let fileSystem = FileManagerProjectFileSystem()
        if xcode {
            guard let detection = ProjectDetector.findXcodeArtifact(at: input, fileSystem: fileSystem) else {
                throw ValidationError("Xcode 프로젝트(.xcworkspace/.xcodeproj)를 찾지 못했습니다: '\(input)'.")
            }
            return MirrorSetup.xcodeMirrorsPath(artifactPath: detection.primaryPath ?? input, kind: detection.kind)
        }
        // 1) **입력 경로 자체를 먼저 검증**한다 — 존재하지 않음(pathNotFound)·일반 파일(notAProject)이면 던진다.
        //    상향 탐색보다 먼저 해야 오타 subpath(`/repo/SourcesTypo`)가 조상 패키지(`/repo`)로 조용히 흡수되지
        //    않는다(#75 Codex 리뷰 R8 — R7에서 상향 탐색을 앞에 두며 생긴 회귀 수정).
        let detection = try ProjectDetector.detect(at: input, fileSystem: fileSystem)
        // 2) 입력이 **직접** Xcode 산출물(`App.xcworkspace`/`App.xcodeproj`)을 가리키면 — 디렉터리 스캔으로 발견한 게
        //    아니라 `primaryPath == input` — 조상 `Package.swift`보다 Xcode 경로가 우선한다(명시 산출물 지정 의도 존중,
        //    #75 Codex 리뷰 R13). 반면 산출물을 *포함한 디렉터리*는 아래 상향 탐색이 패키지를 우선한다(L2).
        if detection.kind == .xcodeWorkspace || detection.kind == .xcodeProjectOnly, detection.primaryPath == input {
            return MirrorSetup.xcodeMirrorsPath(artifactPath: input, kind: detection.kind)
        }
        // 3) SwiftPM 패키지 루트를 **상향 탐색 우선**한다 — 하위 디렉터리에 Xcode 산출물이 있어도 패키지가 우선이다
        //    (`--xcode` 없이 실행할 때 SwiftPM 미러가 누락되지 않도록, #75 Codex 리뷰 R7).
        if let root = MirrorSetup.resolveProjectRoot(from: input, io: io) {
            return MirrorSetup.defaultPath(projectRoot: root)
        }
        // 4) 패키지가 없으면: `--path`가 (디렉터리 스캔으로) Xcode 산출물을 담으면 Xcode 경로, 그 외(비-프로젝트
        //    디렉터리)는 오류 — SwiftPM이 쓰지 않을 파일을 만들지 않는다(#75 Codex 리뷰 R7).
        switch detection.kind {
        case .xcodeWorkspace, .xcodeProjectOnly:
            return MirrorSetup.xcodeMirrorsPath(artifactPath: detection.primaryPath ?? input, kind: detection.kind)
        case .swiftPackage:
            return MirrorSetup.defaultPath(projectRoot: input)   // 경계 방어(resolveProjectRoot가 못 찾은 경우)
        case .unknown:
            throw ValidationError("SwiftPM 패키지(Package.swift)도 Xcode 프로젝트도 찾지 못했습니다: '\(input)'. 패키지 경로를 확인하거나 --xcode로 Xcode 프로젝트를 지정하세요.")
        }
    }

    /// planAdd/planImport 실패를 사용자 메시지로 변환한다. ``FileSafety`` 계열(심링크·읽기 불가 등)은 원인을 구분해
    /// 보여주고(경로만 — 파일 내용/토큰은 미노출), 그 외(엔드포인트 형식·자격증명·비-JSON)는 generic 메시지로 둔다.
    /// 원본 URL/내용은 어떤 경로로도 verbatim 출력하지 않는다(토큰 벡터 차단).
    static func failureMessage(_ error: any Error) -> String {
        if let fsError = error as? FileSafetyError {
            return "미러 설정 파일을 안전하게 쓸 수 없습니다: \(fsError.description)"
        }
        return "미러 매핑을 처리하지 못했습니다(엔드포인트 형식·자격증명 오류이거나 mirrors.json이 표준 JSON 객체가 아님 — 덮어쓰지 않았습니다)."
    }

    static func report(_ plan: FileWritePlan, dryRun: Bool, path: String) {
        print(dryRun ? "[dry-run] 적용하지 않고 계획만 출력합니다." : "mirrors.json을 갱신합니다(\(path)).")
        print("  - action: \(plan.action)")
        if let backup = plan.backupPath { print("  - 백업: \(backup)") }
        if !plan.diff.isEmpty {
            print("  변경 미리보기(mirrors.json):")
            for line in plan.diff.split(separator: "\n", omittingEmptySubsequences: false) { print("    \(line)") }
        }
        if dryRun { print("[dry-run] 디스크를 변경하지 않았습니다.") }
    }
}
