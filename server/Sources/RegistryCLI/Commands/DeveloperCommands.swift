import ArgumentParser
import Foundation

/// Phase 5 개발자 CLI 명령의 **골격(placeholder)**. 루트 `swiftregistry`가 하위 명령으로 나열하고(`--help`),
/// 실제 동작은 후속 이슈에서 구현한다. 각 스텁은 "미구현" 안내를 **stderr**로 출력하고 **비-제로**로 종료해
/// 스크립트가 placeholder를 성공으로 오인하지 않게 한다(완료 기준의 `--help` 나열은 충족, 동작은 후속).
private func stubNotImplemented(_ command: String, issue: String) throws -> Never {
    FileHandle.standardError.write(Data("'swiftregistry \(command)'는 아직 구현되지 않았습니다(Phase 5 — \(issue)).\n".utf8))
    throw ExitCode.failure
}

/// `swiftregistry setup` — 프로젝트(SwiftPM/Xcode)가 레지스트리를 사용하도록 구성한다. 실제 구현은 #59/#60.
struct Setup: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup",
        abstract: "프로젝트(SwiftPM/Xcode)가 레지스트리를 사용하도록 구성한다(구현 예정)."
    )
    func run() throws { try stubNotImplemented("setup", issue: "#59/#60") }
}

/// `swiftregistry doctor` — 레지스트리 구성·경로를 진단한다. 실제 구현은 #61.
struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "레지스트리 구성·경로를 진단한다(구현 예정)."
    )
    func run() throws { try stubNotImplemented("doctor", issue: "#61") }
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
