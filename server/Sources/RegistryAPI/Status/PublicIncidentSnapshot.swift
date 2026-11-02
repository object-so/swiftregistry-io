import Foundation
import RegistryCore

/// Configuration failure remains distinct from a valid empty curated history.
enum PublicIncidentSnapshot: Equatable, Sendable {
    case available(PublicIncidentFeed)
    case unavailable

    init(data: Data?) {
        guard let data, let feed = try? PublicIncidentFeed.parse(data) else {
            self = .unavailable
            return
        }
        self = .available(feed)
    }

    // Loaded once; no environment path, external URL, or request-time file reads.
    static let bundled: Self = {
        // Bundle.module traps when its entire bundle is missing. Use the installed SwiftPM layout, with no build-path fallback.
        #if os(Linux)
        let bundleName = "swiftregistry_RegistryAPI.resources"
        #else
        let bundleName = "swiftregistry_RegistryAPI.bundle"
        #endif
        let url = Bundle.main.bundleURL.appendingPathComponent(bundleName, isDirectory: true)
            .appendingPathComponent("public-incidents.json")
        guard let file = try? FileHandle(forReadingFrom: url) else { return .unavailable }
        defer { try? file.close() }
        return Self(data: try? file.read(upToCount: PublicIncidentFeed.maximumBytes + 1))
    }()
}
