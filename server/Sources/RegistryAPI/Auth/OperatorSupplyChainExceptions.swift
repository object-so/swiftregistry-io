import Foundation
import RegistryCore
import SQLKit
import Vapor

struct SupplyChainExceptionApproval: Equatable, Sendable {
    let candidateID: UUID
    let reportRevision: UUID
    let source: ReleaseSupplyChainPolicy.Source
    let identifier: String
    let expiresAtEpochSeconds: Int
}

enum OperatorSupplyChainExceptions {
    struct Candidate: Content {
        let candidateID: UUID
        let organizationID: UUID
        let packageID: UUID
        let version: String
        let archiveSHA256: String
        let provenanceSHA256: String
        let sbomSHA256: String
        let expiresAt: Date
    }

    struct Finding: Content {
        let source: ReleaseSupplyChainPolicy.Source
        let reportRevision: UUID
        let identifiers: [String]
        let dataUpdatedAt: Date?
        let databaseSHA256: String?
        let validUntil: Date?
        let available: Bool
    }

    struct ExistingException: Content {
        let id: UUID
        let source: ReleaseSupplyChainPolicy.Source
        let identifier: String
        let expiresAt: Date
    }

    struct Review: Content {
        let candidate: Candidate
        let findings: [Finding]
        let activeExceptions: [ExistingException]
    }

    static func review(_ id: UUID, on sql: any SQLDatabase) async throws -> Review {
        guard let candidate = try await sql.raw("""
            SELECT e.id AS "candidateID", s.organization_id AS "organizationID", e.package_id AS "packageID", e.version,
                   e.archive_sha256 AS "archiveSHA256", e.provenance_sha256 AS "provenanceSHA256", e.sbom_sha256 AS "sbomSHA256",
                   e.expires_at AS "expiresAt"
            FROM candidate_release_evidence e JOIN packages p ON p.id = e.package_id JOIN scopes s ON s.id = p.scope_id
            WHERE e.id = \(bind: id) AND e.builder_id IS NOT NULL AND e.expires_at > clock_timestamp()
            """).first(decoding: Candidate.self) else { throw Abort(.notFound) }
        let findings = try await sql.raw("""
            SELECT r.source, r.revision AS "reportRevision", r.identifiers, r.data_updated_at AS "dataUpdatedAt",
                   r.database_sha256 AS "databaseSHA256", r.valid_until AS "validUntil",
                   r.source_available AS available
            FROM candidate_supply_chain_reports r JOIN candidate_release_evidence e
              USING (package_id, version, archive_sha256, provenance_sha256)
            WHERE e.id = \(bind: id) ORDER BY r.source
            """).all(decoding: Finding.self)
        let exceptions = try await sql.raw("""
            SELECT x.id, x.source, x.identifier, x.expires_at AS "expiresAt"
            FROM candidate_supply_chain_exceptions x JOIN candidate_release_evidence e
              USING (package_id, version, archive_sha256, provenance_sha256)
            WHERE e.id = \(bind: id) AND x.revoked_at IS NULL AND x.approved_report_revision IS NOT NULL
              AND x.expires_at > clock_timestamp()
            ORDER BY x.approved_at DESC, x.id LIMIT 100
            """).all(decoding: ExistingException.self)
        return .init(candidate: candidate, findings: findings, activeExceptions: exceptions)
    }

    static func approve(_ input: SupplyChainExceptionApproval, reason: String, actor: UUID, on sql: any SQLDatabase) async throws -> UUID {
        guard try await sql.raw("""
            SELECT id FROM candidate_release_evidence WHERE id = \(bind: input.candidateID) FOR UPDATE
            """).first() != nil else { throw Abort(.notFound) }
        // Recheck the report and deadline after obtaining the same candidate lock used at publication.
        let expires = Date(timeIntervalSince1970: TimeInterval(input.expiresAtEpochSeconds))
        guard let row = try await sql.raw("""
            INSERT INTO candidate_supply_chain_exceptions
                (package_id, version, archive_sha256, provenance_sha256, source, identifier, reason,
                 approved_by, approved_at, expires_at, approved_report_revision)
            SELECT e.package_id, e.version, e.archive_sha256, e.provenance_sha256, r.source,
                   \(bind: input.identifier), \(bind: reason), \(bind: actor), clock_timestamp(), \(bind: expires), r.revision
            FROM candidate_release_evidence e
            JOIN package_supply_chain_policies p USING (package_id)
            JOIN candidate_supply_chain_reports r USING (package_id, version, archive_sha256, provenance_sha256)
            WHERE e.id = \(bind: input.candidateID) AND e.builder_id IS NOT NULL AND r.revision = \(bind: input.reportRevision)
              AND r.source = \(bind: input.source.rawValue) AND \(bind: input.identifier) = ANY (r.identifiers)
              AND (CASE WHEN r.source = 'osv' THEN p.reject_advisories ELSE \(bind: input.identifier) = ANY (p.prohibited_licenses) END)
              AND (r.source <> 'osv' OR (r.database_sha256 IS NOT NULL AND r.valid_until > clock_timestamp()))
              AND r.source_available AND r.data_updated_at <= r.queried_at AND r.queried_at <= clock_timestamp()
              AND r.data_updated_at > clock_timestamp() - make_interval(secs => p.max_age_seconds)
              AND \(bind: expires) > clock_timestamp() AND \(bind: expires) <= e.expires_at
              AND NOT EXISTS (SELECT 1 FROM releases WHERE package_id = e.package_id AND version = e.version)
              AND NOT EXISTS (
                  SELECT 1 FROM candidate_supply_chain_exceptions x
                  WHERE x.package_id = e.package_id AND x.version = e.version AND x.archive_sha256 = e.archive_sha256
                    AND x.provenance_sha256 = e.provenance_sha256 AND x.source = r.source AND x.identifier = \(bind: input.identifier)
                    AND x.revoked_at IS NULL AND x.approved_report_revision IS NOT NULL AND x.expires_at > clock_timestamp()
              )
            FOR SHARE OF r
            RETURNING id
            """).first() else { throw Abort(.conflict) }
        let exceptionID = try row.decode(column: "id", as: UUID.self)
        try await sql.raw("""
            INSERT INTO supply_chain_exception_history
                (exception_id, candidate_id, org_id, package_id, version, archive_sha256, provenance_sha256, sbom_sha256,
                 report_revision, source, identifier, expires_at)
            SELECT x.id, e.id, s.organization_id, e.package_id, e.version, e.archive_sha256, e.provenance_sha256,
                   e.sbom_sha256, x.approved_report_revision, x.source, x.identifier, x.expires_at
            FROM candidate_supply_chain_exceptions x JOIN candidate_release_evidence e
              USING (package_id, version, archive_sha256, provenance_sha256)
            JOIN packages p ON p.id = e.package_id JOIN scopes s ON s.id = p.scope_id
            WHERE x.id = \(bind: exceptionID)
            """).run()
        return exceptionID
    }

    static func revoke(_ id: UUID, on sql: any SQLDatabase) async throws {
        guard try await sql.raw("""
            UPDATE candidate_supply_chain_exceptions SET revoked_at = clock_timestamp()
            WHERE id = \(bind: id) AND revoked_at IS NULL RETURNING id
            """).first() != nil else { throw Abort(.notFound) }
    }
}
