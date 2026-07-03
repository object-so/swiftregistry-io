import ArgumentParser
import Foundation
import RegistryCore

/// `swiftregistry mirror` — SwiftPM 의존성 미러(`mirrors.json`)를 구성·점검하는 명령군(#75). 실제 계획·병합·백업·
/// 정규화 로직은 ``RegistryCore``(``MirrorSetup``)에 두고, 여기서는 ArgumentParser 배선과 dry-run/diff 출력만 한다.
struct MirrorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mirror",
        abstract: "SwiftPM 의존성 미러(mirrors.json)를 구성·점검한다(add·import·doctor).",
        subcommands: [MirrorAdd.self, MirrorImport.self, MirrorDoctor.self]
    )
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
