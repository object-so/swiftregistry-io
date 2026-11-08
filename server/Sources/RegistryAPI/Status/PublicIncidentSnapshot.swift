import Foundation
import RegistryCore

private final class IncidentResourceBundleAnchor {}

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
        // Bundle.module traps when its entire bundle is missing. Use only the installed resource directory.
        #if os(Linux)
        let resourceDirectory = Bundle.main.bundleURL.appendingPathComponent("swiftregistry_RegistryAPI.resources", isDirectory: true)
        #else
        let resourceDirectory = [Bundle.main.resourceURL, Bundle(for: IncidentResourceBundleAnchor.self).resourceURL, Bundle.main.bundleURL]
            .compactMap { $0?.appendingPathComponent("swiftregistry_RegistryAPI.bundle", isDirectory: true) }
            .compactMap { Bundle(url: $0)?.resourceURL }
            .first
        guard let resourceDirectory else { return .unavailable }
        #endif
        let url = resourceDirectory.appendingPathComponent("public-incidents.json")
        guard let file = try? FileHandle(forReadingFrom: url) else { return .unavailable }
        defer { try? file.close() }
        return Self(data: try? file.read(upToCount: PublicIncidentFeed.maximumBytes + 1))
    }()
}
