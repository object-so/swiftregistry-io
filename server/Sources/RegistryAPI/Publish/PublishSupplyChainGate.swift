import Fluent
import Foundation
import RegistryCore
import SQLKit

enum PublishSupplyChainGate {
    typealias Policy = ReleaseSupplyChainPolicy

    private struct Candidate: Decodable {
        let provenance_sha256: String
        let sbom_sha256: String
        let expires_at: Date
    }

    private struct Report: Decodable {
        let source: Policy.Source
        let queried_at: Date
        let data_updated_at: Date?
        let source_available: Bool
        let coverage_complete: Bool
        let identifiers: [String]
        let database_sha256: String?
        let valid_until: Date?
    }

    private struct Approval: Decodable {
        let source: Policy.Source
        let identifier: String
        let reason: String
        let approved_by: UUID
        let approved_at: Date
        let expires_at: Date
    }

    struct Record: Encodable, Sendable {
        let decision: Policy.Decision
        let mode: Policy.Mode
        let archiveSHA256: String
        let provenanceSHA256: String?
        let sbomSHA256: String?
        let evaluatedAt: Date
        let gaps: [String: Policy.EvidenceGap]
        let findingCounts: [String: Int]
        let queriedAt: [String: Date]
        let dataUpdatedAt: [String: Date]
        let databaseSHA256: String?
        let exceptionCount: Int
    }

    static func evaluate(package: UUID, version: String, archive: String, on sql: any SQLDatabase) async throws -> Record? {
        guard let config = try await PackageSupplyChainPolicyStore.settings(package: package, on: sql) else { return nil }
        let policy = try Policy(mode: config.mode, maxAge: TimeInterval(config.maxAgeSeconds),
            rejectAdvisories: config.rejectAdvisories, prohibitedLicenses: Set(config.prohibitedLicenses))
        let selected = try await sql.raw("""
            SELECT provenance_sha256, sbom_sha256, expires_at FROM candidate_release_evidence
            WHERE package_id = \(bind: package) AND version = \(bind: version) AND archive_sha256 = \(bind: archive)
              AND builder_id IS NOT NULL AND expires_at > clock_timestamp()
            ORDER BY verified_at DESC, provenance_sha256 LIMIT 1 FOR SHARE
            """).first(decoding: Candidate.self)
        var observed: [Report] = []
        var exceptions: [Policy.Exception] = []
        var databaseSHA256: String?
        let target = Policy.Target(packageID: package, version: version, archiveSHA256: archive,
            sbomSHA256: selected?.sbom_sha256 ?? "")
        if let selected {
            observed = try await sql.raw("""
                SELECT source, queried_at, data_updated_at, source_available, coverage_complete, identifiers, database_sha256, valid_until
                FROM candidate_supply_chain_reports
                WHERE package_id = \(bind: package) AND version = \(bind: version) AND archive_sha256 = \(bind: archive)
                  AND provenance_sha256 = \(bind: selected.provenance_sha256)
                FOR SHARE
                """).all(decoding: Report.self)
            let approvals = try await sql.raw("""
                SELECT source, identifier, reason, approved_by, approved_at, expires_at
                FROM candidate_supply_chain_exceptions
                WHERE package_id = \(bind: package) AND version = \(bind: version) AND archive_sha256 = \(bind: archive)
                  AND provenance_sha256 = \(bind: selected.provenance_sha256) AND revoked_at IS NULL
                  AND approved_report_revision IS NOT NULL
                  AND expires_at > clock_timestamp()
                ORDER BY id FOR SHARE
                """).all(decoding: Approval.self)
            exceptions = approvals.map { .init(target: target, source: $0.source, identifier: $0.identifier,
                reason: $0.reason, approvedBy: $0.approved_by, approvedAt: $0.approved_at, expiresAt: $0.expires_at) }
        }
        guard let clock = try await sql.raw("SELECT clock_timestamp() AS evaluated_at").first() else {
            throw BillingPersistenceError.sqlRequired
        }
        let at = try clock.decode(column: "evaluated_at", as: Date.self)
        let current = selected.flatMap { $0.expires_at > at ? $0 : nil }
        var reports: [Policy.Source: Policy.Report] = [:]
        for row in observed {
            if row.source == .osv { databaseSHA256 = row.database_sha256 }
            let signed = row.source == .osv && row.database_sha256 != nil
            let available = row.source_available && (!signed || row.valid_until.map({ $0 > at }) == true)
            let updated = row.source == .osv && !signed ? nil : row.data_updated_at
            reports[row.source] = .init(target: target, source: row.source, queriedAt: row.queried_at,
                dataUpdatedAt: updated, sourceAvailable: available, coverageComplete: row.coverage_complete,
                identifiers: Set(row.identifiers))
        }
        let result = Policy.evaluate(policy, target: target, reports: current == nil ? [:] : reports,
            exceptions: current == nil ? [] : exceptions, now: at)
        return Record(decision: result.decision, mode: config.mode, archiveSHA256: archive,
            provenanceSHA256: current?.provenance_sha256, sbomSHA256: current?.sbom_sha256, evaluatedAt: at,
            gaps: Dictionary(uniqueKeysWithValues: result.gaps.map { ($0.key.rawValue, $0.value) }),
            findingCounts: Dictionary(uniqueKeysWithValues: result.findings.map { ($0.key.rawValue, $0.value.count) }),
            queriedAt: current == nil ? [:] : Dictionary(uniqueKeysWithValues: reports.map { ($0.key.rawValue, $0.value.queriedAt) }),
            dataUpdatedAt: current == nil ? [:] : Dictionary(uniqueKeysWithValues: reports.compactMap { source, report in
                report.dataUpdatedAt.map { (source.rawValue, $0) }
            }),
            databaseSHA256: current == nil ? nil : databaseSHA256,
            exceptionCount: result.acceptedExceptions.count)
    }

    static func enqueueAlert(_ record: Record, organization: UUID, package: UUID, version: String, on db: any Database) async throws {
        guard [.warn, .hold, .reject].contains(record.decision) else { return }
        struct Alert: Encodable {
            let event: ObservationEvent
            let decision: Policy.Decision
            let gaps: [String: Policy.EvidenceGap]
            let findingCounts: [String: Int]
        }
        let event = ObservationEvent.supplyChainPolicyAlert
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let alert = Alert(event: event, decision: record.decision, gaps: record.gaps, findingCounts: record.findingCounts)
        let payload = try encoder.encode(alert)
        let fingerprint = SourceArchiveChecksum.sha256Hex(Array(payload))
        let key = "\(package.uuidString)/\(version)/\(record.archiveSHA256)/\(fingerprint)"
        try await ObservationEvents.enqueue(org: organization, event: event, key: key,
            payload: String(decoding: payload, as: UTF8.self), on: db, at: record.evaluatedAt)
    }

    static func attachEvidence(_ record: Record, releaseID: UUID, package: UUID, version: String, on sql: any SQLDatabase) async throws {
        guard let provenance = record.provenanceSHA256, let sbom = record.sbomSHA256 else { return }
        guard try await sql.raw("""
            INSERT INTO release_provenance (release_id, document_sha256, archive_sha256, document, builder_id, verified_at)
            SELECT \(bind: releaseID), provenance_sha256, archive_sha256, provenance, builder_id, verified_at
            FROM candidate_release_evidence WHERE package_id = \(bind: package) AND version = \(bind: version)
              AND archive_sha256 = \(bind: record.archiveSHA256) AND provenance_sha256 = \(bind: provenance)
              AND sbom_sha256 = \(bind: sbom)
            RETURNING document_sha256
            """).first() != nil, try await sql.raw("""
            INSERT INTO release_sboms (release_id, provenance_sha256, document_sha256, document, linked_at)
            SELECT \(bind: releaseID), provenance_sha256, sbom_sha256, sbom, verified_at
            FROM candidate_release_evidence WHERE package_id = \(bind: package) AND version = \(bind: version)
              AND archive_sha256 = \(bind: record.archiveSHA256) AND provenance_sha256 = \(bind: provenance)
              AND sbom_sha256 = \(bind: sbom)
            RETURNING document_sha256
            """).first() != nil else { throw PublishStoreError.supplyChainEvidencePending }
    }

}
