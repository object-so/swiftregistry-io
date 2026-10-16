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
        guard let url = Bundle.module.url(forResource: "public-incidents", withExtension: "json"),
              let file = try? FileHandle(forReadingFrom: url) else { return .unavailable }
        defer { try? file.close() }
        return Self(data: try? file.read(upToCount: PublicIncidentFeed.maximumBytes + 1))
    }()
}
