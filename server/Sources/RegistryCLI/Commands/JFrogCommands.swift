import ArgumentParser
import Foundation
import RegistryAPI
import RegistryCore

struct JFrogCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "jfrog", abstract: "JFrog 연결을 점검하고 SwiftPM 설정을 생성한다.",
        subcommands: [JFrogGenerateConfig.self, JFrogTestAuth.self, JFrogSync.self])
}

struct JFrogGenerateConfig: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "generate-config", abstract: "JFrog SwiftPM 설정을 비파괴 머지한다.")
    @OptionGroup var options: SetupOptions
    @ArgumentParser.Option(name: .customLong("mirror"), help: "원본=미러 매핑(반복 가능).")
    var mirrors: [String] = []
    @ArgumentParser.Flag(name: .customLong("xcode"), help: "Xcode 프로젝트로 취급해 xcshareddata의 설정에 쓴다(Package.swift가 함께 있어도).")
    var xcode: Bool = false

    func run() throws { try execute(io: FileManagerFileSafetyIO(), output: { print($0) }) }

    func execute(io: FileSafetyIO, output: (String) -> Void) throws {
        do {
            let connection = try JFrogConfigGenerator.Connection(baseURL: options.url, authReference: .environmentVariable("SWIFTREGISTRY_TOKEN"))
            let mappings = try mirrors.map { value -> JFrogConfigGenerator.Mirror in
                let pair = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { throw ValidationError("--mirror는 원본=미러 형식이어야 합니다.") }
                return .init(original: String(pair[0]), mirror: String(pair[1]))
            }
            // 설정 디렉터리는 mirror 명령과 같은 규칙으로 정한다. 패키지와 Xcode 프로젝트가 함께 있는 루트에서는
            // 기본이 패키지(`.swiftpm/configuration`)이고, Xcode 가 읽는 위치에 쓰려면 `--xcode` 를 준다.
            let path = try MirrorRunner.mirrorsPath(for: options.path, xcode: xcode, io: io)
            let plans = try JFrogSetup.plan(connection: connection, scopes: options.scopes, mirrors: mappings,
                configurationDirectory: (path as NSString).deletingLastPathComponent, now: Date(), io: io)
            output(options.dryRun ? "[dry-run] 적용하지 않고 계획만 출력합니다." : "JFrog SwiftPM 설정을 구성합니다.")
            for plan in plans {
                output("  - action: \(plan.action)")
                if let backup = plan.backupPath { output("  - 백업: \(backup)") }
                if !plan.diff.isEmpty { output("  변경 미리보기(\((plan.path as NSString).lastPathComponent)):\n\(plan.diff)") }
            }
            if !options.dryRun {
                // 두 파일을 **함께** 적용한다 — 둘째가 실패하면 첫째를 되돌린다. 하나씩 적용하며 «완료»를 찍으면,
                // 둘째에서 실패했을 때 설정이 반쯤 바뀐 채 오류로 끝난다.
                try FileSafety.applyAll(plans, io: io)
                for plan in plans { output("완료: \(plan.path)") }
            }
            if options.dryRun { output("[dry-run] 디스크를 변경하지 않았습니다.") }
            output(JFrogConfigGenerator.credentialHint(for: connection))
        } catch let error as ValidationError {
            throw error   // --mirror 형식 오류 등 이미 구체적인 메시지는 그대로 전달한다.
        } catch FileSafetyError.partiallyApplied(let paths) {
            // 되돌리지 못한 파일이 있으면 어느 파일인지 알려야 한다(경로는 시크릿이 아니다).
            throw ValidationError(FileSafetyError.partiallyApplied(paths).description)
        } catch {
            throw ValidationError("JFrog 설정을 안전하게 생성하지 못했습니다(프로젝트·URL·매핑·설정 파일을 확인하세요).")
        }
    }
}

struct JFrogTestAuth: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "test-auth", abstract: "JFrog 도달 가능성과 토큰 인증을 점검한다.",
        discussion: """
        토큰 없이(--token-env 생략): 0 = 도달 가능(엔드포인트가 HTTP 로 응답함 — 비공개 저장소의 401·403 포함), \
        1 = 차단되었거나 연결할 수 없음.
        토큰과 함께: 0 = 토큰의 유효성까지 확인됨, 1 = 실패(차단·연결 불가·토큰 거부·2xx 가 아닌 응답), \
        2 = 2xx 이고 토큰이 거부되지 않았지만 **토큰이 유효한지는 확인하지 못함**.
        이 점검은 토큰의 거부(401)만 확정할 수 있다. 엔드포인트가 익명 접근을 허용하거나 Authorization 을 무시하면 \
        틀린 토큰에도 2xx 가 오므로, 2xx 를 «토큰이 통했다»로 보고하지 않는다.
        """)

    /// 도달은 가능하지만 준 토큰의 유효성을 확인하지 못했을 때의 종료 코드(성공 0·실패 1과 구별).
    static let inconclusive = ExitCode(2)
    @ArgumentParser.Option(name: .customLong("url"), help: "JFrog Swift 저장소 base URL(절대 https).")
    var url: String
    @ArgumentParser.Option(name: .customLong("token-env"), help: "토큰을 읽을 환경변수 이름(생략하면 인증 없이 점검).")
    var tokenEnv: String?

    func run() async throws {
        try await execute(environment: ProcessInfo.processInfo.environment, check: JFrogConnectionCheck.run, output: { print($0) })
    }

    /// - Parameter check: 실제 점검(주입 가능 — 테스트는 네트워크를 쓰지 않는다). 운영에서는 서버의 연결 점검과 같은 구현이다.
    func execute(environment: [String: String], check: (String, String?) async -> JFrogAuthResult,
                 output: (String) -> Void) async throws {
        guard !OutboundPolicy.noOutbound(environment["REGISTRY_NO_OUTBOUND"]) else {
            output("blocked")
            throw ExitCode.failure
        }
        let token: String?
        if let tokenEnv {
            guard let value = environment[tokenEnv], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("토큰 환경변수가 비어 있습니다.")
            }
            token = value
        } else { token = nil }
        let connection: JFrogConfigGenerator.Connection
        do { connection = try .init(baseURL: url, authReference: .environmentVariable("SWIFTREGISTRY_TOKEN")) }
        catch { output("blocked"); throw ExitCode.failure }
        if let token, token.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            output("blocked"); throw ExitCode.failure
        }
        let result = await check(connection.baseURL, token)
        output(result.status.rawValue)
        guard token != nil else {
            // 토큰 없는 점검이 묻는 것은 «도달할 수 있는가»다. 비공개 저장소는 익명 요청에 401·403 으로 답하는데,
            // 그것은 엔드포인트가 살아 있다는 뜻이다. HTTP 응답을 받았으면 성공이고, 차단·연결 불가만 실패다.
            switch result.status {
            case .ok, .unauthorized, .forbidden, .unexpected: return
            case .blocked, .unreachable: throw ExitCode.failure
            }
        }
        if result.status != .ok { throw ExitCode.failure }
        // 토큰을 줬는데 «통했다»는 증거가 없으면 성공으로 끝내지 않는다 — 스크립트가 0 을 «토큰 유효»로 읽는다.
        if result.authenticated != true {
            output("토큰은 거부되지 않았지만 유효한지는 확인하지 못했습니다(이 엔드포인트의 응답만으로는 구별할 수 없습니다).")
            throw Self.inconclusive
        }
    }
}

struct JFrogSync: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "sync", abstract: "JFrog 동기화 placeholder를 실행한다.")
    func run() throws { try execute(output: { print($0) }) }
    func execute(output: (String) -> Void) throws {
        let state = try JFrogSyncState.idle.transitioning(to: .queued).transitioning(to: .running).transitioning(to: .stubComplete)
        output(state.rawValue)
        output("실제 동기화는 후속 페이즈로 이월되었습니다.")
    }
}
