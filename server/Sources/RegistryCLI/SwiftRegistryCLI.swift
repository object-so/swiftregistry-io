import ArgumentParser
import Vapor
import Fluent
import RegistryAPI
import RegistryCore

/// `swiftregistry` — Swift Registry 서버 + 개발자 CLI.
/// 서버: serve / migrate / seed. 자격증명: login / logout. 개발자: setup / doctor / analyze /
/// resolve-test / mirror(구현 완료 — DeveloperCommands.swift).
@main
struct SwiftRegistryCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swiftregistry",
        abstract: "Swift Registry server CLI",
        version: SwiftRegistry.version,
        subcommands: [
            Serve.self, Migrate.self, Seed.self, Login.self, Logout.self, AdminCommand.self,
            Setup.self, Doctor.self, Analyze.self, ResolveTest.self, MirrorCommand.self, JFrogCommand.self, SigningCommand.self, TrustCommand.self, CICommand.self,
        ],
        defaultSubcommand: Serve.self
    )
}

/// serve/migrate 공통 옵션. `--env`/`--environment`는 SWIFTREGISTRY_ENV보다 우선한다.
struct EnvironmentOptions: ParsableArguments {
    // ArgumentParser.Option 으로 한정한다(Vapor/ConsoleKit에도 Option 타입이 있어 모호해지므로).
    @ArgumentParser.Option(
        name: [.customLong("environment"), .customLong("env"), .customShort("e")],
        help: "실행 환경: development | production | testing. SWIFTREGISTRY_ENV보다 우선합니다."
    )
    var environment: String?
}

/// Vapor Application 을 구성해 실행/종료까지 안전하게 처리한다.
func withApplication(
    environment explicit: String?,
    _ body: (Application) async throws -> Void
) async throws {
    let env = try makeEnvironment(commandName: "swiftregistry", explicit: explicit)
    try await RegistryLogging.bootstrap(environment: env)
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

    @OptionGroup var env: EnvironmentOptions

    func run() async throws {
        try await withApplication(environment: env.environment) { app in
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

    @OptionGroup var env: EnvironmentOptions

    func run() async throws {
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            try await app.autoMigrate()
            app.logger.notice("migrations applied")
        }
    }
}

struct Seed: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "seed",
        abstract: "마이그레이션을 적용하고 데모 데이터(org/scope/package/release)를 멱등 생성한다."
    )

    @OptionGroup var env: EnvironmentOptions

    func run() async throws {
        try await withApplication(environment: env.environment) { app in
            // 데모 데이터는 운영 DB를 오염시키므로 production에서는 거부한다(dev/test 전용).
            guard app.environment != .production else {
                throw ValidationError("seed는 production 환경에서 실행할 수 없습니다(데모 데이터 — dev/test 전용).")
            }
            try await configure(app, servingHTTP: false)
            try await app.autoMigrate()
            try await DemoSeed.run(on: app.db)
            // #26: SEED_ARTIFACTS=1 + S3 구성 시 데모 소스 아카이브를 MinIO에 업로드 + Artifact 시드(멱등).
            try await ArtifactSeed.runIfEnabled(on: app)
            app.logger.notice("demo data seeded")
        }
    }
}
