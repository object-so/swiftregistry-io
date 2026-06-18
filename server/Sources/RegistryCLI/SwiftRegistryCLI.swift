import ArgumentParser
import Vapor
import RegistryAPI
import RegistryCore

/// `swiftregistry` — Swift Registry 서버 CLI.
/// Phase 0: serve / migrate / version. (setup·doctor·analyze 등 개발자 CLI는 Phase 5.)
@main
struct SwiftRegistryCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swiftregistry",
        abstract: "Swift Registry server CLI",
        version: SwiftRegistry.version,
        subcommands: [Serve.self, Migrate.self],
        defaultSubcommand: Serve.self
    )
}

/// Vapor Application 을 구성해 실행/종료까지 안전하게 처리한다.
/// arguments 를 고정해 Vapor 가 ArgumentParser 의 하위 명령 인자를 잘못 해석하지 않게 한다.
private func withApplication(_ body: (Application) async throws -> Void) async throws {
    let env = try Environment.detect(arguments: ["swiftregistry"])
    let app = try await Application.make(env)
    do {
        try await body(app)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

struct Serve: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "serve",
        abstract: "Registry API 서버를 실행한다."
    )

    func run() async throws {
        try await withApplication { app in
            try await configure(app)
            try await app.execute()
        }
    }
}

struct Migrate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "migrate",
        abstract: "데이터베이스 마이그레이션을 실행한다."
    )

    func run() async throws {
        try await withApplication { app in
            try await configure(app)
            try await app.autoMigrate()
            app.logger.notice("migrations applied")
        }
    }
}
