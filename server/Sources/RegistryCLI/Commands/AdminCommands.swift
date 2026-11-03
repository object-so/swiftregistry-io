import ArgumentParser
import Foundation
import RegistryAPI
import Vapor

struct AdminCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "admin", abstract: "서버 로컬 관리자 도구(운영 DB 접근 권한 필요).",
        subcommands: [AdminResetPassword.self])
}

struct AdminResetPassword: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "reset-password", abstract: "메일 없이 1회용 비밀번호 재설정 링크를 표준출력에 출력한다.")
    @ArgumentParser.Option(help: "기존 계정 이메일.") var email: String
    @OptionGroup var env: EnvironmentOptions

    func run() async throws {
        guard let origin = Environment.get("APP_ORIGIN"), !origin.isEmpty else {
            throw ValidationError("APP_ORIGIN이 필요합니다.")
        }
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            let link = try await administratorPasswordReset(app, email: email, appOrigin: origin)
            // Bearer capability: stdout only, never the application logger.
            print(link.absoluteString)
        }
    }
}
