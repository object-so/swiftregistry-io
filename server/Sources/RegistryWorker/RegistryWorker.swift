import Vapor
import RegistryAPI
import RegistryCore
import ArgumentParser
import Fluent
import FluentPostgresDriver

/// 기본 실행은 예약 작업을 처리하며, gc 하위 명령은 한 번 실행한다.
@main
struct RegistryWorkerMain: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "registry-worker", version: SwiftRegistry.version,
        subcommands: [CollectArtifacts.self])

    func run() async throws {
        let env = try makeEnvironment(commandName: "registry-worker")
        try await RegistryLogging.bootstrap(environment: env)
        let app = try await Application.make(env)
        do {
            try configureArtifactGC(app, databaseURL: secretEnv("DATABASE_URL"))
            let jobs: [any ScheduledJob] = [UsageRollupJob()] + (try observationJobs(app)) + (try billingJobs(app)) + (try asyncPublishJobs(app))
            let defaultTransferSpool = Environment.get("REGISTRY_TRANSFER_CAPTURE") == "true"
                ? "/var/lib/swiftregistry/transfers" : nil
            let transferDirectory = Environment.get("REGISTRY_TRANSFER_LOG_DIRECTORY") ?? defaultTransferSpool
            if let transferDirectory, !transferDirectory.hasPrefix("/") {
                throw ValidationError("Registry transfer spool directory must be absolute.")
            }
            let deliverySpool = transferDirectory.map { DownloadDeliverySpool(directory: URL(fileURLWithPath: $0, isDirectory: true)) }
            while !Task.isCancelled {
                var drained = false
                if let deliverySpool {
                    do { drained = try await deliverySpool.drainAvailable(on: app.db) }
                    catch is CancellationError { throw CancellationError() }
                    catch { app.logger.error("Download delivery collection failed; checkpoint retained.") }
                }
                var usageBillingAllowed = false
                do {
                    usageBillingAllowed = try await DownloadDeliverySpool.automaticUsageBillingAllowed(
                        afterDrainingSpool: drained, on: app.db)
                } catch is CancellationError { throw CancellationError() }
                catch { app.logger.error("Download billing cutover could not be confirmed.") }
                if !usageBillingAllowed, jobs.contains(where: { $0.requiresCompleteDownloadLedger }) {
                    app.logger.warning("Automatic usage billing paused until the download delivery spool is caught up.")
                }
                for job in jobs where usageBillingAllowed || !job.requiresCompleteDownloadLedger {
                    do { try await JobScheduler.run(job, on: app.db) }
                    catch is CancellationError { throw CancellationError() }
                    catch { app.logger.error("예약 작업 실패; 다음 주기에 재시도합니다.", metadata: ["job": "\(job.name)"]) }
                }
                try await Task.sleep(for: .seconds(60))
            }
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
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
