import ArgumentParser
import Fluent
import Foundation
import RegistryAPI
import RegistryCore

struct AdminDownloadBillingCutover: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "download-billing-cutover",
        abstract: "Review or explicitly schedule the one-way transition to measured download usage.")

    @ArgumentParser.Option(help: "Start of the current deployment's verification window, ISO 8601 UTC.")
    var verifiedSince: String

    @ArgumentParser.Option(help: "A future, ten-minute UTC boundary in ISO 8601 UTC.")
    var effectiveAt: String?

    @ArgumentParser.Flag(help: "Schedule the cutover in the configured database after review.")
    var execute = false

    @OptionGroup var env: EnvironmentOptions

    func run() async throws {
        let since = try Self.utcDate(verifiedSince)
        let at = try effectiveAt.map(Self.utcDate)
        if execute && at == nil { throw ValidationError("--effective-at is required with --execute.") }
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            let cutover = DownloadBillingCutover(database: app.db)
            let status = try await cutover.readiness(verifiedSince: since)
            print("Collector caught up: \(status.caughtUp). Public delivery: \(status.publicDelivery). Signed delivery: \(status.signedDelivery).")
            if let existing = status.scheduledAt {
                print("Existing cutover: \(ISO8601DateFormatter().string(from: existing)).")
            }
            guard execute, let at else {
                print("Readiness review only. No cutover was scheduled.")
                return
            }
            guard status.ready, at > Date(), FluentTransferLedger.bucketStart(at) == at else {
                throw ValidationError("Cutover requires verified delivery evidence and a future aligned UTC boundary.")
            }
            try await cutover.schedule(at: at, verifiedSince: since)
            print("Measured download billing scheduled for \(ISO8601DateFormatter().string(from: at)).")
        }
    }

    private static func utcDate(_ value: String) throws -> Date {
        guard value.hasSuffix("Z"), let date = ISO8601DateFormatter().date(from: value) else {
            throw ValidationError("Use an ISO 8601 UTC date ending with Z.")
        }
        return date
    }
}
