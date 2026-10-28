import Vapor
import RegistryAPI
import RegistryCore
import ArgumentParser
import Fluent
import FluentPostgresDriver

/// 기본 실행은 서비스 수명을 유지하며, 명시적인 gc 하위 명령은 외부 스케줄러용으로 한 번 실행한다.
@main
struct RegistryWorkerMain: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "registry-worker", version: SwiftRegistry.version,
        subcommands: [CollectArtifacts.self])

    func run() async throws {
        let env = try makeEnvironment(commandName: "registry-worker")
        try await RegistryLogging.bootstrap(environment: env)
        Logger(label: "RegistryWorker").notice("RegistryWorker started (stub) — version \(SwiftRegistry.version)")
        // 컨테이너가 중지(SIGTERM/SIGKILL)될 때까지 살아 있는 상태를 유지한다.
        while true {
            try await Task.sleep(for: .seconds(3600))
        }
    }
}

struct CollectArtifacts: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "gc", abstract: "Collect unreferenced source archives once; no automatic schedule.")

    @ArgumentParser.Option(help: "Required minimum object age in hours; choose the approved retention policy.")
    var minimumAgeHours: Double

    @ArgumentParser.Flag(help: "Confirm every writer uses durable claims and older/external writers are drained or fenced.")
    var writersFenced = false

    mutating func validate() throws {
        guard minimumAgeHours.isFinite, minimumAgeHours > 0, (minimumAgeHours * 3600).isFinite else {
            throw ValidationError("--minimum-age-hours must be finite and greater than zero.")
        }
        guard writersFenced else { throw ValidationError("--writers-fenced is required after writer rollout and drain.") }
    }

    func run() async throws {
        let env = try makeEnvironment(commandName: "registry-worker")
        try await RegistryLogging.bootstrap(environment: env)
        let app = try await Application.make(env)
        do {
            try configureArtifactGC(app, databaseURL: secretEnv("DATABASE_URL"))
            let deleted = try await collectArtifactGarbage(on: app, olderThan: Date().addingTimeInterval(-minimumAgeHours * 3600), writersFenced: writersFenced)
            app.logger.notice("Artifact GC completed", metadata: ["orphans_swept": "\(deleted)"])
        } catch {
            try? await app.asyncShutdown()
            throw ValidationError("Artifact GC failed; inspect confirmed-deletion metrics and retained claims. No automatic recovery was attempted.")
        }
        try await app.asyncShutdown()
    }
}

// GC owns no HTTP routes, authentication services or Redis clients.
func configureArtifactGC(_ app: Application, databaseURL: String?) throws {
    guard let databaseURL, !databaseURL.isEmpty else { throw ArtifactGarbageCollectionError.databaseNotConfigured }
    app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: databaseURL)), as: .psql)
}
