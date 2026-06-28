import ArgumentParser
import Foundation
import RegistryCore

/// Phase 5 개발자 CLI 명령의 **골격(placeholder)**. 루트 `swiftregistry`가 하위 명령으로 나열하고(`--help`),
/// 실제 동작은 후속 이슈에서 구현한다. 각 스텁은 "미구현" 안내를 **stderr**로 출력하고 **비-제로**로 종료해
/// 스크립트가 placeholder를 성공으로 오인하지 않게 한다(완료 기준의 `--help` 나열은 충족, 동작은 후속).
private func stubNotImplemented(_ command: String, issue: String) throws -> Never {
    FileHandle.standardError.write(Data("'swiftregistry \(command)'는 아직 구현되지 않았습니다(Phase 5 — \(issue)).\n".utf8))
    throw ExitCode.failure
}

/// `swiftregistry doctor` — 레지스트리 구성·경로의 건강 상태를 진단한다(#61). 잘못된 경로, 누락·손상된 registries.json,
/// 레지스트리/scope 미설정, 인증 선언 여부를 보고한다(자격증명 값 미노출). 오류가 있으면 종료 코드 1.
struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "레지스트리 구성·경로의 건강 상태를 진단한다."
    )

    @ArgumentParser.Option(name: [.customLong("path")], help: "진단할 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    func run() throws {
        let report = RegistryDoctor.diagnose(
            path: path, fileSystem: FileManagerProjectFileSystem(), io: FileManagerFileSafetyIO())
        for item in report.items {
            print("[\(item.severity.rawValue)] \(item.title)")
            if let detail = item.detail { print("       \(detail)") }
        }
        if report.hasError {
            throw ExitCode.failure   // 오류 항목이 있으면 비-제로 종료(CI 게이트로 사용 가능)
        }
    }
}

/// `swiftregistry analyze` — Git URL과 레지스트리 식별자 충돌을 분석한다. 실제 구현은 #62.
struct Analyze: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "analyze",
        abstract: "Git URL과 레지스트리 식별자 충돌을 분석한다(구현 예정)."
    )
    func run() throws { try stubNotImplemented("analyze", issue: "#62") }
}

/// `swiftregistry resolve-test` — 의존성 resolution을 검증한다. 실제 구현은 #63.
struct ResolveTest: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "resolve-test",
        abstract: "의존성 resolution을 검증한다(구현 예정)."
    )
    func run() throws { try stubNotImplemented("resolve-test", issue: "#63") }
}
