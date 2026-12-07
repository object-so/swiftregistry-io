import Fluent
import Foundation
import RegistryCore
import SQLKit

protocol CandidateAdvisoryScanning: Sendable {
    func scan(packageURLs: [String]) async throws -> CandidateAdvisorySnapshot
}

struct CandidateAdvisorySnapshot: Sendable {
    let identifiers: Set<String>
    // A live query completion time is not a provider database generation timestamp.
    let dataUpdatedAt: Date?
    let databaseSHA256: String?
    let validUntil: Date?
    let coverageComplete: Bool

    init(identifiers: Set<String>, dataUpdatedAt: Date?, databaseSHA256: String? = nil, validUntil: Date? = nil,
         coverageComplete: Bool = true) {
        self.identifiers = identifiers
        self.dataUpdatedAt = dataUpdatedAt
        self.databaseSHA256 = databaseSHA256
        self.validUntil = validUntil
        self.coverageComplete = coverageComplete
    }
}

struct CandidateSupplyChainScanJob: LeasedScheduledJob {
    let name = "candidate-supply-chain-scan"
    let interval: TimeInterval = 60
    let scanner: (any CandidateAdvisoryScanning)?
    let offline: SignedCandidateAdvisoryScanner?

    init(scanner: (any CandidateAdvisoryScanning)?, offline: SignedCandidateAdvisoryScanner? = nil) {
        self.scanner = scanner
        self.offline = offline
    }

    private struct Candidate: Decodable {
        let id: UUID
        let package_id: UUID
        let organization_id: UUID
        let version: String
        let archive_sha256: String
        let provenance_sha256: String
        let sbom_sha256: String
        let sbom: Data
        let visibility: PackageVisibility
        let allow_external_osv: Bool
    }

    private struct Report {
        let updated: Date?
        let available: Bool
        let complete: Bool
        let identifiers: [String]
        var databaseSHA256: String?
        var validUntil: Date?
    }

    func runOutsideTransaction(_ lease: ScheduledJobLease) async throws {
        let candidates: [Candidate] = try await lease.transaction { db in
            try await PublishJobs.sql(db).raw("""
                SELECT e.id, e.package_id, s.organization_id, e.version, e.archive_sha256, e.provenance_sha256, e.sbom_sha256, e.sbom, p.visibility, policy.allow_external_osv
                FROM candidate_release_evidence e JOIN packages p ON p.id = e.package_id
                JOIN scopes s ON s.id = p.scope_id
                JOIN package_supply_chain_policies policy ON policy.package_id = e.package_id
                LEFT JOIN candidate_supply_chain_reports r
                  ON r.package_id = e.package_id AND r.version = e.version AND r.archive_sha256 = e.archive_sha256
                  AND r.provenance_sha256 = e.provenance_sha256 AND r.source = 'osv'
                WHERE e.builder_id IS NOT NULL AND e.expires_at > clock_timestamp()
                  AND NOT EXISTS (SELECT 1 FROM releases WHERE package_id = e.package_id AND version = e.version)
                  AND (r.queried_at IS NULL OR r.queried_at <
                       clock_timestamp() - make_interval(secs => least(300, greatest(1, policy.max_age_seconds / 2))))
                ORDER BY r.queried_at NULLS FIRST, e.verified_at, e.id LIMIT 8
                """).all(decoding: Candidate.self)
        }
        for candidate in candidates {
            try Task.checkCancellation()
            let inventory = try? CandidateSBOMInventory.read(candidate.sbom, sha256: candidate.sbom_sha256)
            let license = Report(updated: inventory?.timestamp, available: inventory != nil,
                complete: inventory?.licenseCoverage == true, identifiers: inventory?.licenses.sorted() ?? [])
            let advisory = try await scan(inventory, candidate: candidate, lease: lease)
            try await lease.transaction { db in
                let sql = try PublishJobs.sql(db)
                guard try await sql.raw("""
                    SELECT id FROM organizations WHERE id = \(bind: candidate.organization_id) FOR KEY SHARE
                    """).first() != nil, try await sql.raw("""
                    SELECT e.id FROM candidate_release_evidence e
                    JOIN packages p ON p.id = e.package_id JOIN scopes s ON s.id = p.scope_id
                    WHERE e.id = \(bind: candidate.id) AND e.sbom_sha256 = \(bind: candidate.sbom_sha256)
                      AND e.expires_at > clock_timestamp() AND s.organization_id = \(bind: candidate.organization_id)
                    FOR UPDATE OF e
                    """).first() != nil, try await sql.raw("""
                    SELECT id FROM releases WHERE package_id = \(bind: candidate.package_id) AND version = \(bind: candidate.version)
                    """).first() == nil else { return }
                try await persist(license, source: .cyclonedx, candidate: candidate, on: sql)
                try await persist(advisory, source: .osv, candidate: candidate, on: sql)
                if let decision = try await PublishSupplyChainGate.evaluate(package: candidate.package_id, version: candidate.version,
                    archive: candidate.archive_sha256, on: sql) {
                    try await PublishSupplyChainGate.enqueueAlert(decision, organization: candidate.organization_id,
                        package: candidate.package_id, version: candidate.version, on: db)
                }
            }
        }
    }

    private func scan(_ inventory: CandidateSBOMInventory?, candidate: Candidate, lease: ScheduledJobLease) async throws -> Report {
        let unavailable = Report(updated: nil, available: false, complete: false, identifiers: [])
        guard let inventory else { return unavailable }
        let source: any CandidateAdvisoryScanning
        if let offline {
            source = offline
        } else {
            guard let scanner, candidate.visibility == .public, candidate.allow_external_osv else { return unavailable }
            let stillPublic = try await lease.transaction { db in
                try await PublishJobs.sql(db).raw("""
                    SELECT e.id FROM candidate_release_evidence e JOIN packages p ON p.id = e.package_id
                    JOIN package_supply_chain_policies policy ON policy.package_id = e.package_id
                    WHERE e.id = \(bind: candidate.id) AND p.visibility = 'public' AND policy.allow_external_osv
                      AND e.expires_at > clock_timestamp()
                    """).first() != nil
            }
            guard stillPublic else { return unavailable }
            source = scanner
        }
        guard !inventory.packageURLs.isEmpty else {
            return Report(updated: nil, available: true, complete: false, identifiers: [])
        }
        guard inventory.packageURLs.count <= 1000 else { return unavailable }
        do {
            let snapshot = try await source.scan(packageURLs: inventory.packageURLs)
            guard snapshot.identifiers.count <= 10000 else { return unavailable }
            return Report(updated: snapshot.databaseSHA256 == nil ? nil : snapshot.dataUpdatedAt, available: true,
                complete: inventory.vulnerabilityCoverage && snapshot.coverageComplete, identifiers: snapshot.identifiers.sorted(),
                databaseSHA256: snapshot.databaseSHA256, validUntil: snapshot.validUntil)
        } catch is CancellationError { throw CancellationError() }
        catch { return unavailable }
    }

    private func persist(_ report: Report, source: ReleaseSupplyChainPolicy.Source, candidate: Candidate, on sql: any SQLDatabase) async throws {
        try await sql.raw("""
            INSERT INTO candidate_supply_chain_reports
                (package_id, version, archive_sha256, provenance_sha256, source, queried_at, data_updated_at,
                 source_available, coverage_complete, identifiers, database_sha256, valid_until)
            VALUES (\(bind: candidate.package_id), \(bind: candidate.version), \(bind: candidate.archive_sha256),
                    \(bind: candidate.provenance_sha256), \(bind: source.rawValue), clock_timestamp(), \(bind: report.updated),
                    \(bind: report.available), \(bind: report.complete), \(bind: report.identifiers), \(bind: report.databaseSHA256), \(bind: report.validUntil))
            ON CONFLICT (package_id, version, archive_sha256, provenance_sha256, source) DO UPDATE
              SET queried_at = EXCLUDED.queried_at, data_updated_at = EXCLUDED.data_updated_at,
                  source_available = EXCLUDED.source_available, coverage_complete = EXCLUDED.coverage_complete,
                  identifiers = EXCLUDED.identifiers, database_sha256 = EXCLUDED.database_sha256, valid_until = EXCLUDED.valid_until
            """).run()
    }
}
