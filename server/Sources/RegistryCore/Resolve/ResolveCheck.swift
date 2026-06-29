import Foundation

/// `swiftregistry resolve-test`의 **순수 로직**(#63). 프로젝트 종류에 맞는 resolve 명령(SwiftPM `swift package resolve`
/// 또는 Xcode `xcodebuild -resolvePackageDependencies`)을 고르고, **주입된** ``ResolveProcessRunner``로 실행한 결과를
/// 성공/실패/건너뜀으로 해석한다. 프로세스 실행 자체는 CLI의 실제 러너가 담당하므로 이 로직은 fake 러너로 결정적 테스트된다.
/// **자격증명 비노출**: resolve 출력의 토큰·Authorization·URL userinfo를 마스킹해 보고한다(보안 제품).

/// 실행할 resolve 명령(실행 파일·인자·작업 디렉터리).
public struct ResolveCommand: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]
    public let directory: String

    public init(executable: String, arguments: [String], directory: String) {
        self.executable = executable
        self.arguments = arguments
        self.directory = directory
    }

    /// 사람이 읽는 명령 문자열(보고용).
    public var description: String { ([executable] + arguments).joined(separator: " ") }
}

/// 외부 프로세스 실행 결과(종료 코드 + 출력). 출력은 stdout/stderr 합본.
public struct ProcessExecution: Equatable, Sendable {
    public let exitCode: Int32
    public let output: String

    public init(exitCode: Int32, output: String) {
        self.exitCode = exitCode
        self.output = output
    }
}

/// resolve 프로세스 실행 실패 사유.
public enum ProcessRunError: Error, Equatable {
    /// 실행 파일을 찾을 수 없음(예: `swift`/`xcodebuild` 미설치) — 검증 건너뜀으로 처리한다.
    case notFound(String)
    /// 시간 초과(hang).
    case timedOut
}

/// resolve 프로세스를 실행하는 추상화(테스트는 fake, CLI는 Foundation Process 러너 주입).
public protocol ResolveProcessRunner {
    func run(_ command: ResolveCommand) throws -> ProcessExecution
}

/// resolve 검증 결과.
public enum ResolveOutcome: String, Equatable, Sendable {
    case success
    case failure
    /// 도구 미설치·프로젝트 종류 불명 등으로 검증을 수행할 수 없음(실패와 구분).
    case skipped
}

/// resolve 검증 리포트.
public struct ResolveReport: Equatable, Sendable {
    public let outcome: ResolveOutcome
    public let commandDescription: String
    public let summary: String
    /// resolve 도구 종료 코드(건너뜀·실행 불가면 nil).
    public let exitCode: Int32?

    public init(outcome: ResolveOutcome, commandDescription: String, summary: String, exitCode: Int32?) {
        self.outcome = outcome
        self.commandDescription = commandDescription
        self.summary = summary
        self.exitCode = exitCode
    }

    /// 실패면 true(CLI 종료 코드 1). 건너뜀은 실패가 아니다(검증 불가).
    public var failed: Bool { outcome == .failure }
}

/// 의존성 resolve를 실제로 실행해 검증하는 순수 로직(#63).
public enum ResolveCheck {
    /// 프로젝트 종류에 맞는 resolve 명령. 종류 불명이면 nil. `scratchPath`(격리 빌드/캐시 디렉터리)가 주어지면 기존
    /// `.build`·공유 캐시를 쓰지 않고 **clean resolve**를 강제해, 설정한 레지스트리를 실제로 접촉하는지 검증한다(#63 R1-4 —
    /// 캐시에서 성공하면 registry 미접촉으로 검증 의미가 없으므로). 플래그 검증: Context7(swift package resolve 옵션).
    public static func command(for detection: ProjectDetection, scratchPath: String? = nil) -> ResolveCommand? {
        switch detection.kind {
        case .swiftPackage:
            var arguments = ["package", "resolve", "--package-path", detection.root]
            if let scratchPath { arguments += ["--scratch-path", scratchPath, "--disable-dependency-cache"] }
            return ResolveCommand(executable: "swift", arguments: arguments, directory: detection.root)
        case .xcodeWorkspace, .xcodeProjectOnly:
            let path = detection.primaryPath ?? detection.root
            let flag = detection.kind == .xcodeWorkspace ? "-workspace" : "-project"
            var arguments = ["-resolvePackageDependencies", flag, path]
            if let scratchPath {
                // 클론·DerivedData 위치 격리 + **-disablePackageRepositoryCache**로 로컬 repo 캐시까지 비활성 — 따뜻한
                // 캐시에서 성공해 registry를 실제 접촉하지 않는 것을 막는다(R2-1; xcodebuild help로 플래그 확인).
                arguments += ["-clonedSourcePackagesDirPath", scratchPath,
                              "-derivedDataPath", (scratchPath as NSString).appendingPathComponent("DerivedData"),
                              "-disablePackageRepositoryCache"]
            }
            return ResolveCommand(executable: "xcodebuild", arguments: arguments, directory: detection.root)
        case .unknown:
            return nil
        }
    }

    /// 프로젝트의 resolve를 주입된 러너로 실행하고 결과를 해석한다(출력은 자격증명 마스킹). 도구 미설치·종류 불명은 건너뜀.
    /// `scratchPath`가 주어지면 clean resolve를 강제한다(캐시·기존 빌드 무시 — 실제 레지스트리 접촉 검증).
    public static func run(detection: ProjectDetection, runner: ResolveProcessRunner, scratchPath: String? = nil) -> ResolveReport {
        guard let command = command(for: detection, scratchPath: scratchPath) else {
            return ResolveReport(outcome: .skipped, commandDescription: "(없음)",
                                 summary: "프로젝트 종류를 알 수 없어 resolve를 실행할 수 없습니다 — SwiftPM/Xcode 프로젝트인지 확인하세요.", exitCode: nil)
        }
        do {
            let execution = try runner.run(command)
            let excerpt = summaryExcerpt(maskCredentials(execution.output))
            if execution.exitCode == 0 {
                return ResolveReport(outcome: .success, commandDescription: command.description,
                                     summary: ["의존성 resolve 성공.", excerpt].filter { !$0.isEmpty }.joined(separator: "\n"), exitCode: 0)
            }
            return ResolveReport(outcome: .failure, commandDescription: command.description,
                                 summary: ["의존성 resolve 실패(종료 코드 \(execution.exitCode)).", excerpt].filter { !$0.isEmpty }.joined(separator: "\n"), exitCode: execution.exitCode)
        } catch ProcessRunError.notFound(let tool) {
            return ResolveReport(outcome: .skipped, commandDescription: command.description,
                                 summary: "resolve 도구 '\(tool)'를 찾을 수 없습니다 — 설치 후 다시 시도하세요(검증 건너뜀).", exitCode: nil)
        } catch ProcessRunError.timedOut {
            return ResolveReport(outcome: .failure, commandDescription: command.description,
                                 summary: "resolve가 시간 초과되었습니다 — 네트워크·레지스트리 접근을 확인하세요.", exitCode: nil)
        } catch {
            return ResolveReport(outcome: .failure, commandDescription: command.description,
                                 summary: "resolve 실행 중 오류: \(error)", exitCode: nil)
        }
    }

    /// 출력의 자격증명(토큰·Authorization·URL userinfo·민감 query)을 마스킹한다. resolve 로그가 CI에 남아도 비밀이 새지 않도록.
    static func maskCredentials(_ text: String) -> String {
        let patterns: [(String, String)] = [
            ("(?i)(authorization:\\s*).+", "$1***"),                                    // Authorization: Bearer xxx (값 전체)
            ("(?i)(bearer\\s+)\\S+", "$1***"),                                          // Bearer xxx (base64 `+/=` 포함 전체 토큰)
            ("(?i)([?&](?:token|access[_-]?token|api[_-]?key|apikey|password|secret)=)[^&\\s]+", "$1***"), // ?token=xxx (대소문자 무시)
            ("://[^/@\\s]+@", "://***@"),                                                // scheme://user:pass@host → ://***@host
        ]
        var result = text
        for (pattern, template) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    /// 출력에서 핵심 발췌(마지막 비어 있지 않은 줄 N개) — resolve 진단은 보통 끝부분에 있다.
    static func summaryExcerpt(_ text: String, maxLines: Int = 20) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.suffix(maxLines).joined(separator: "\n")
    }
}
