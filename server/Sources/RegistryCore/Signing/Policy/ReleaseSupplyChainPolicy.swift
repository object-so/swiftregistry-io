import Foundation

public struct ReleaseSupplyChainPolicy: Sendable, Equatable {
    public enum Mode: String, Codable, Sendable { case monitor, warn, enforce }
    public enum Source: String, Codable, Sendable, CaseIterable { case osv, cyclonedx }
    public enum Decision: String, Codable, Sendable { case notConfigured, allow, observe, warn, hold, reject }
    public enum EvidenceGap: String, Codable, Sendable { case missing, mismatched, stale, incomplete, unavailable }

    public struct Target: Sendable, Equatable {
        public let packageID: UUID
        public let version: String
        public let archiveSHA256: String
        public let sbomSHA256: String

        public init(packageID: UUID, version: String, archiveSHA256: String, sbomSHA256: String) {
            self.packageID = packageID
            self.version = version
            self.archiveSHA256 = archiveSHA256
            self.sbomSHA256 = sbomSHA256
        }
    }

    public struct Report: Sendable, Equatable {
        public let target: Target
        public let source: Source
        public let queriedAt: Date
        public let dataUpdatedAt: Date?
        public let sourceAvailable: Bool
        public let coverageComplete: Bool
        public let identifiers: Set<String>

        public init(target: Target, source: Source, queriedAt: Date, dataUpdatedAt: Date?, sourceAvailable: Bool, coverageComplete: Bool,
                    identifiers: Set<String>) {
            self.target = target
            self.source = source
            self.queriedAt = queriedAt
            self.dataUpdatedAt = dataUpdatedAt
            self.sourceAvailable = sourceAvailable
            self.coverageComplete = coverageComplete
            self.identifiers = identifiers
        }
    }

    public struct Exception: Sendable, Equatable {
        public let target: Target
        public let source: Source
        public let identifier: String
        public let reason: String
        public let approvedBy: UUID
        public let approvedAt: Date
        public let expiresAt: Date

        public init(target: Target, source: Source, identifier: String, reason: String, approvedBy: UUID,
                    approvedAt: Date, expiresAt: Date) {
            self.target = target
            self.source = source
            self.identifier = identifier
            self.reason = reason
            self.approvedBy = approvedBy
            self.approvedAt = approvedAt
            self.expiresAt = expiresAt
        }
    }

    public struct Evaluation: Sendable, Equatable {
        public let decision: Decision
        public let gaps: [Source: EvidenceGap]
        public let findings: [Source: Set<String>]
        public let acceptedExceptions: [Exception]
    }

    public enum Failure: Error { case invalidFreshness }

    public let mode: Mode
    public let maxAge: TimeInterval
    public let rejectAdvisories: Bool
    public let prohibitedLicenses: Set<String>

    public init(mode: Mode, maxAge: TimeInterval, rejectAdvisories: Bool, prohibitedLicenses: Set<String>) throws {
        guard maxAge.isFinite, maxAge > 0 else { throw Failure.invalidFreshness }
        self.mode = mode
        self.maxAge = maxAge
        self.rejectAdvisories = rejectAdvisories
        self.prohibitedLicenses = prohibitedLicenses
    }

    /// The caller supplies authoritative, release-bound reports and approvals. An exception can only waive one
    /// confirmed finding for the exact target. Missing, stale and incomplete reports cannot be waived.
    public static func evaluate(_ policy: Self?, target: Target, reports: [Source: Report], exceptions: [Exception],
                                now: Date) -> Evaluation {
        guard let policy else { return Evaluation(decision: .notConfigured, gaps: [:], findings: [:], acceptedExceptions: []) }
        let oldest = now.addingTimeInterval(-policy.maxAge)
        var gaps: [Source: EvidenceGap] = [:]
        var findings: [Source: Set<String>] = [:]
        var accepted: [Exception] = []
        for source in Source.allCases {
            guard let report = reports[source] else { gaps[source] = .missing; continue }
            guard report.target == target, report.source == source else { gaps[source] = .mismatched; continue }
            guard report.sourceAvailable else { gaps[source] = .unavailable; continue }
            guard report.queriedAt > oldest, report.queriedAt <= now else { gaps[source] = .stale; continue }
            if let updated = report.dataUpdatedAt {
                guard updated <= report.queriedAt, updated > oldest else { gaps[source] = .stale; continue }
                if !report.coverageComplete { gaps[source] = .incomplete }
            } else {
                // A timely live OSV query can confirm positive findings without proving an empty database is current.
                gaps[source] = .stale
                guard source == .osv else { continue }
            }
            let flagged: Set<String> = switch source {
            case .osv: policy.rejectAdvisories ? report.identifiers : []
            case .cyclonedx: report.identifiers.intersection(policy.prohibitedLicenses)
            }
            let active = exceptions.filter {
                $0.target == target && $0.source == source && flagged.contains($0.identifier) &&
                    $0.approvedAt <= now && $0.expiresAt > now && !$0.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            accepted.append(contentsOf: active)
            let remaining = flagged.subtracting(active.map(\.identifier))
            if !remaining.isEmpty { findings[source] = remaining }
        }

        let decision: Decision = if gaps.isEmpty && findings.isEmpty {
            .allow
        } else {
            switch policy.mode {
            case .monitor: .observe
            case .warn: .warn
            case .enforce: findings.isEmpty ? .hold : .reject
            }
        }
        return Evaluation(decision: decision, gaps: gaps, findings: findings, acceptedExceptions: accepted)
    }
}
