import FluentKit
import Foundation

public struct OSVDependency: Codable, Equatable, Sendable {
    public let url: String
    public let version: String
    public init(url: String, version: String) { self.url = url; self.version = version }
}
public struct OSVVulnerability: Codable, Equatable, Sendable {
    public let id: String
    public let summary: String
    public let severity: String
    public init(id: String, summary: String, severity: String) { self.id = id; self.summary = summary; self.severity = severity }
}
public protocol OSVQuerying: Sendable {
    /// One result per input, same order. Production handles pagination and full-record enrichment.
    func query(_ dependencies: [OSVDependency]) async throws -> [[OSVVulnerability]]
}
public enum OSVFailure: Error { case invalidDocument, invalidResponse, unavailable }

public enum OSVDependencies {
    public static func parse(_ content: String) throws -> [OSVDependency] {
        guard content.utf8.count <= 1_048_576 else { throw OSVFailure.invalidDocument }
        let data = Data(content.utf8)
        _ = try PackageResolved.parse(data)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pins = (root["pins"] ?? (root["object"] as? [String: Any])?["pins"]) as? [[String: Any]] else {
            throw OSVFailure.invalidDocument
        }
        return try pins.compactMap { pin in
            if let kind = pin["kind"] as? String, kind != "remoteSourceControl" { return nil }
            guard let raw = (pin["location"] ?? pin["repositoryURL"]) as? String,
                  let version = (pin["state"] as? [String: Any])?["version"] as? String, !version.isEmpty else { return nil }
            guard let url = URL(string: raw), ["https", "http", "ssh"].contains(url.scheme ?? ""), url.host != nil,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw OSVFailure.invalidDocument }
            return OSVDependency(url: raw, version: version)
        }
    }
}

public struct OSVScanJob: LeasedScheduledJob {
    public let name = "osv-scan"
    public let interval: TimeInterval = 86400
    private let client: any OSVQuerying
    private let now: @Sendable () -> Date
    public init(client: any OSVQuerying, now: @escaping @Sendable () -> Date = { Date() }) { self.client = client; self.now = now }
    public static func enabled(_ get: (String) -> String?) -> Bool { get("OSV_SCAN_ENABLED") == "true" }

    public func run(_ db: any Database) async throws {}

    func runOutsideTransaction(_ lease: ScheduledJobLease) async throws {
        var offset = 0
        while true {
            let releases = try await Release.query(on: lease.database).sort(\.$id).range(offset..<(offset + 100)).all()
            if releases.isEmpty { break }
            for release in releases {
                let id = try release.requireID()
                let document = try await ReleaseDependencyDocument.query(on: lease.database).filter(\.$release.$id == id).first()?.content
                let fetchedAt = now()
                let dependencies = document.flatMap { try? OSVDependencies.parse($0) }
                var findings: [String: OSVVulnerability] = [:]
                if let dependencies {
                    for start in stride(from: 0, to: dependencies.count, by: 100) {
                        try await lease.transaction { _ in }
                        let batch = Array(dependencies[start..<min(start + 100, dependencies.count)])
                        let results = try await client.query(batch)
                        guard results.count == batch.count else { throw OSVFailure.invalidResponse }
                        for finding in results.flatMap({ $0 }) { findings[finding.id] = finding }
                    }
                }
                let observed = findings.values.sorted { $0.id < $1.id }
                try await lease.transaction { db in
                    guard try await Release.find(id, on: db) != nil else { return }
                    let current = try await ReleaseDependencyDocument.query(on: db).filter(\.$release.$id == id).first()?.content
                    guard current == document else { return }
                    let status = try await ReleaseScanStatus.query(on: db).filter(\.$release.$id == id).first() ?? ReleaseScanStatus()
                    status.$release.id = id
                    status.fetchedAt = fetchedAt
                    if let dependencies {
                        try await VulnerabilityFinding.query(on: db).filter(\.$release.$id == id).delete()
                        for finding in observed {
                            let row = VulnerabilityFinding()
                            row.$release.id = id
                            row.osvID = finding.id
                            row.summary = finding.summary
                            row.severity = finding.severity
                            row.fetchedAt = fetchedAt
                            try await row.create(on: db)
                        }
                        status.status = dependencies.isEmpty ? "no_versioned_git_dependencies" : "scanned"
                    } else {
                        status.status = document == nil ? "no_dependency_information" : "invalid_dependency_information"
                    }
                    try await status.save(on: db)
                }
            }
            offset += releases.count
        }
    }
}
