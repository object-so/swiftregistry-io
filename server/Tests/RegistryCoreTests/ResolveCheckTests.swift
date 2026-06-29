import Foundation
import Testing
@testable import RegistryCore

/// `resolve-test`의 순수 로직(#63) — 주입된 fake 러너로 명령 선택·성공/실패/건너뜀 해석·자격증명 마스킹을 결정적 검증.
@Suite("의존성 resolve 검증(resolve-test)")
struct ResolveCheckTests {
    /// 주입 가능한 fake 프로세스 러너 — 받은 명령을 기록하고 미리 정한 결과/에러를 돌려준다.
    private final class FakeRunner: ResolveProcessRunner, @unchecked Sendable {
        var received: ResolveCommand?
        let result: Result<ProcessExecution, Error>
        init(_ result: Result<ProcessExecution, Error>) { self.result = result }
        func run(_ command: ResolveCommand) throws -> ProcessExecution {
            received = command
            return try result.get()
        }
    }

    private func detection(_ kind: ProjectKind, primary: String? = nil, root: String = "/proj") -> ProjectDetection {
        ProjectDetection(kind: kind, primaryPath: primary, root: root)
    }

    @Test("SwiftPM 프로젝트는 `swift package resolve`를 선택한다")
    func selectsSwiftPackageCommand() {
        let command = ResolveCheck.command(for: detection(.swiftPackage, root: "/proj"))
        #expect(command?.executable == "swift")
        #expect(command?.arguments == ["package", "resolve", "--package-path", "/proj"])
    }

    @Test("Xcode workspace/xcodeproj는 xcodebuild -resolvePackageDependencies를 선택한다")
    func selectsXcodeCommand() {
        let ws = ResolveCheck.command(for: detection(.xcodeWorkspace, primary: "/proj/App.xcworkspace"))
        #expect(ws?.executable == "xcodebuild")
        #expect(ws?.arguments == ["-resolvePackageDependencies", "-workspace", "/proj/App.xcworkspace"])
        let proj = ResolveCheck.command(for: detection(.xcodeProjectOnly, primary: "/proj/App.xcodeproj"))
        #expect(proj?.arguments == ["-resolvePackageDependencies", "-project", "/proj/App.xcodeproj"])
        #expect(ResolveCheck.command(for: detection(.unknown)) == nil)
    }

    @Test("종료 코드 0이면 성공으로 보고한다(종료 코드 0)")
    func reportsSuccess() {
        let runner = FakeRunner(.success(ProcessExecution(exitCode: 0, output: "Resolving dependencies\nFetched ...")))
        let report = ResolveCheck.run(detection: detection(.swiftPackage), runner: runner)
        #expect(report.outcome == .success)
        #expect(!report.failed)
        #expect(report.exitCode == 0)
        #expect(runner.received?.executable == "swift")
    }

    @Test("종료 코드 비-0이면 실패로 보고한다(종료 코드 1)")
    func reportsFailure() {
        let runner = FakeRunner(.success(ProcessExecution(exitCode: 1, output: "error: registry ... 401 Unauthorized")))
        let report = ResolveCheck.run(detection: detection(.swiftPackage), runner: runner)
        #expect(report.outcome == .failure)
        #expect(report.failed)
        #expect(report.exitCode == 1)
        #expect(report.summary.contains("401"))
    }

    @Test("도구 미설치(notFound)는 실패가 아니라 건너뜀으로 구분한다")
    func skipsWhenToolMissing() {
        let runner = FakeRunner(.failure(ProcessRunError.notFound("xcodebuild")))
        let report = ResolveCheck.run(detection: detection(.xcodeWorkspace, primary: "/proj/App.xcworkspace"), runner: runner)
        #expect(report.outcome == .skipped)
        #expect(!report.failed)
        #expect(report.summary.contains("xcodebuild"))
    }

    @Test("프로젝트 종류 불명은 러너 호출 없이 건너뜀")
    func skipsUnknownProject() {
        let runner = FakeRunner(.success(ProcessExecution(exitCode: 0, output: "")))
        let report = ResolveCheck.run(detection: detection(.unknown), runner: runner)
        #expect(report.outcome == .skipped)
        #expect(runner.received == nil, "종류 불명이면 러너를 호출하지 않아야")
    }

    @Test("시간 초과는 실패로 보고한다")
    func reportsTimeout() {
        let runner = FakeRunner(.failure(ProcessRunError.timedOut))
        let report = ResolveCheck.run(detection: detection(.swiftPackage), runner: runner)
        #expect(report.outcome == .failure)
        #expect(report.summary.contains("시간 초과"))
    }

    @Test("출력의 자격증명(토큰·Authorization·userinfo·query)을 마스킹한다")
    func masksCredentials() {
        let raw = """
        GET https://user:s3cr3t@reg.example.com/p?token=ABCDEF123 HTTP/1.1
        Authorization: Bearer ZYXW9876tok
        bearer LMNOP/base64+token==
        """
        let runner = FakeRunner(.success(ProcessExecution(exitCode: 1, output: raw)))
        let report = ResolveCheck.run(detection: detection(.swiftPackage), runner: runner)
        for secret in ["s3cr3t", "ABCDEF123", "ZYXW9876tok", "LMNOP/base64+token=="] {
            #expect(!report.summary.contains(secret), "자격증명 노출 금지: \(secret)\n\(report.summary)")
        }
        #expect(report.summary.contains("reg.example.com"), "host는 남아 진단 가능")
    }

    @Test("camelCase/대문자 query 자격증명도 대소문자 무시로 마스킹한다(R1-3)")
    func masksCamelCaseQueryCredentials() {
        let raw = "fetch https://reg.example.com/p?accessToken=AAA111&API_KEY=BBB222&Token=CCC333"
        let runner = FakeRunner(.success(ProcessExecution(exitCode: 1, output: raw)))
        let report = ResolveCheck.run(detection: detection(.swiftPackage), runner: runner)
        for secret in ["AAA111", "BBB222", "CCC333"] {
            #expect(!report.summary.contains(secret), "query 자격증명 노출 금지: \(secret)\n\(report.summary)")
        }
    }

    @Test("scratchPath를 주면 clean resolve 플래그를 붙인다(R1-4)")
    func addsCleanResolveFlags() {
        let swift = ResolveCheck.command(for: detection(.swiftPackage, root: "/proj"), scratchPath: "/tmp/s")
        #expect(swift?.arguments == ["package", "resolve", "--package-path", "/proj", "--scratch-path", "/tmp/s", "--disable-dependency-cache"])
        let xcode = ResolveCheck.command(for: detection(.xcodeWorkspace, primary: "/proj/App.xcworkspace"), scratchPath: "/tmp/s")
        #expect(xcode?.arguments.contains("-clonedSourcePackagesDirPath") == true)
        #expect(xcode?.arguments.contains("/tmp/s") == true)
        #expect(xcode?.arguments.contains("-disablePackageRepositoryCache") == true, "Xcode repo 캐시 비활성(R2-1)")
        // scratchPath 없으면 격리 플래그 미포함(기존 동작).
        #expect(ResolveCheck.command(for: detection(.swiftPackage, root: "/proj"))?.arguments == ["package", "resolve", "--package-path", "/proj"])
    }
}
