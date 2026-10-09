import ArgumentParser
import Foundation
import RegistryCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct JFrogCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "jfrog", abstract: "JFrog 연결을 점검하고 SwiftPM 설정을 생성한다.",
        subcommands: [JFrogGenerateConfig.self, JFrogTestAuth.self, JFrogSync.self])
}

struct JFrogGenerateConfig: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "generate-config", abstract: "JFrog SwiftPM 설정을 비파괴 머지한다.")
    @OptionGroup var options: SetupOptions
    @ArgumentParser.Option(name: .customLong("mirror"), help: "원본=미러 매핑(반복 가능).")
    var mirrors: [String] = []

    func run() throws { try execute(io: FileManagerFileSafetyIO(), output: { print($0) }) }

    func execute(io: FileSafetyIO, output: (String) -> Void) throws {
        do {
            let connection = try JFrogConfigGenerator.Connection(baseURL: options.url, authReference: .environmentVariable("SWIFTREGISTRY_TOKEN"))
            let mappings = try mirrors.map { value -> JFrogConfigGenerator.Mirror in
                let pair = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { throw ValidationError("--mirror는 원본=미러 형식이어야 합니다.") }
                return .init(original: String(pair[0]), mirror: String(pair[1]))
            }
            let path = try MirrorRunner.mirrorsPath(for: options.path, xcode: false, io: io)
            let plans = try JFrogSetup.plan(connection: connection, scopes: options.scopes, mirrors: mappings,
                configurationDirectory: (path as NSString).deletingLastPathComponent, now: Date(), io: io)
            output(options.dryRun ? "[dry-run] 적용하지 않고 계획만 출력합니다." : "JFrog SwiftPM 설정을 구성합니다.")
            for plan in plans {
                output("  - action: \(plan.action)")
                if let backup = plan.backupPath { output("  - 백업: \(backup)") }
                if !plan.diff.isEmpty { output("  변경 미리보기(\((plan.path as NSString).lastPathComponent)):\n\(plan.diff)") }
                if !options.dryRun { try FileSafety.apply(plan, io: io); output("완료: \(plan.path)") }
            }
            if options.dryRun { output("[dry-run] 디스크를 변경하지 않았습니다.") }
            output(JFrogConfigGenerator.credentialHint(for: connection))
        } catch let error as ValidationError {
            throw error   // --mirror 형식 오류 등 이미 구체적인 메시지는 그대로 전달한다.
        } catch {
            throw ValidationError("JFrog 설정을 안전하게 생성하지 못했습니다(프로젝트·URL·매핑·설정 파일을 확인하세요).")
        }
    }
}

struct JFrogTestAuth: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "test-auth", abstract: "JFrog 도달 가능성과 토큰 인증을 점검한다.")
    @ArgumentParser.Option(name: .customLong("url"), help: "JFrog Swift 저장소 base URL(절대 https).")
    var url: String
    @ArgumentParser.Option(name: .customLong("token-env"), help: "토큰을 읽을 환경변수 이름(생략하면 인증 없이 점검).")
    var tokenEnv: String?

    func run() async throws {
        try await execute(environment: ProcessInfo.processInfo.environment, request: Self.request, output: { print($0) })
    }

    func execute(environment: [String: String], request: (String, String?) async throws -> Int,
                 output: (String) -> Void) async throws {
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
        let statusCode = try? await request(connection.baseURL, token)
        let result = JFrogAuthResult.classify(statusCode: statusCode, hasToken: token != nil)
        output(result.status.rawValue)
        if result.status != .ok { throw ExitCode.failure }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func request(_ url: String, _ token: String?) async throws -> Int {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 10
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let endpoint = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "HEAD"
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (_, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return response.statusCode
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
