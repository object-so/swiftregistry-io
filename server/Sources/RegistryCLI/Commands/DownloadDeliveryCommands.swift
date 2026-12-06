import ArgumentParser
import Fluent
import Foundation
import RegistryAPI
import RegistryCore

struct AdminCollectDownloadDeliveries: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "collect-download-deliveries",
        abstract: "Import trusted Caddy access logs from stdin into the download delivery ledger.")

    @OptionGroup var env: EnvironmentOptions

    private static let maximumLineBytes = 1_048_576

    func run() async throws {
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            let store = FluentDownloadDeliveryStore(database: app.db)
            let input = FileHandle.standardInput
            var pending = Data()
            var number = 0
            var recorded = 0
            var duplicates = 0

            func ingest(_ line: Data) async throws {
                number += 1
                guard !line.isEmpty else { return }
                do {
                    guard let event = try DownloadDeliveryEvent.decodeAccessLog(line) else { return }
                    switch try await store.record(event) {
                    case .recorded: recorded += 1
                    case .duplicate: duplicates += 1
                    }
                } catch {
                    throw ValidationError("Download delivery import failed at line \(number).")
                }
            }

            while let chunk = try input.read(upToCount: 65_536), !chunk.isEmpty {
                pending.append(chunk)
                while let end = pending.firstIndex(of: 10) {
                    guard pending.distance(from: pending.startIndex, to: end) <= Self.maximumLineBytes else {
                        throw ValidationError("Download delivery log line exceeds the size limit.")
                    }
                    try await ingest(Data(pending[..<end]))
                    pending.removeSubrange(pending.startIndex...end)
                }
                guard pending.count <= Self.maximumLineBytes else {
                    throw ValidationError("Download delivery log line exceeds the size limit.")
                }
            }
            if !pending.isEmpty { try await ingest(pending) }
            print("Download deliveries recorded: \(recorded). Previously recorded: \(duplicates).")
        }
    }
}
