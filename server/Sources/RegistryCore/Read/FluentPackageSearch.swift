import FluentKit
import Foundation
import SQLKit

public struct PackageSearchRow: Decodable, Sendable {
    public let scope: String
    public let name: String
    public let summary: String?
    public let author: String?
    public let licenseURL: String?
    public let latestVersion: String?
}

public struct PackageSearchPage: Sendable {
    public let results: [PackageSearchRow]
    public let total: Int
    public init(results: [PackageSearchRow], total: Int) {
        self.results = results; self.total = total
    }
}

public enum PackageSearchError: Error { case unavailable }

/// All user values are SQLBind expressions; SQL syntax and column names are compile-time constants.
public struct FluentPackageSearch: Sendable {
    private let database: any Database
    public init(database: any Database) { self.database = database }

    public func search(_ query: SearchQuery?, authorizedOrgIDs: Set<UUID> = [], principal: PackagePrincipal? = nil, limit: Int, offset: Int) async throws -> PackageSearchPage {
        guard let query else {
            guard (1...100).contains(limit), offset >= 0 else { throw SearchQueryError("invalid search pagination") }
            return PackageSearchPage(results: [], total: 0)
        }
        return try await page(query, authorizedOrgIDs: authorizedOrgIDs, principal: principal, limit: limit, offset: offset)
    }

    public func publicCatalog(limit: Int, offset: Int) async throws -> PackageSearchPage {
        try await page(nil, authorizedOrgIDs: [], principal: nil, limit: limit, offset: offset)
    }

    private func page(_ query: SearchQuery?, authorizedOrgIDs: Set<UUID>, principal: PackagePrincipal?, limit: Int, offset: Int) async throws -> PackageSearchPage {
        guard (1...100).contains(limit), offset >= 0 else { throw SearchQueryError("invalid search pagination") }
        do {
            return try await database.transaction { db in
                guard let sql = db as? any SQLDatabase else { throw PackageSearchError.unavailable }
                // PostgreSQL cancels expensive searches with SQLSTATE 57014. Map all backend failures to
                // a non-leaking 503; never retry a cancelled query within the aborted transaction.
                try await sql.raw("SET LOCAL statement_timeout = '2s'").run()
                try await sql.raw("SET LOCAL pg_trgm.similarity_threshold = '0.3'").run()
                try await sql.raw("SET LOCAL pg_trgm.word_similarity_threshold = '0.6'").run()
                let statement: SQLQueryString = Self.statement(query, orgs: authorizedOrgIDs, principal: principal, limit: limit, offset: offset)
                let rows: [any SQLRow] = try await sql.raw(statement).all()
                guard let row = rows.first else { throw PackageSearchError.unavailable }
                let total = try row.decode(column: "total", as: Int.self)
                let result: [PackageSearchRow] = try rows.compactMap { row -> PackageSearchRow? in
                    if try row.decodeNil(column: "scope") { return nil }
                    return try row.decode(model: PackageSearchRow.self)
                }
                return PackageSearchPage(results: result, total: total)
            }
        } catch { throw PackageSearchError.unavailable }
    }

    /// Shared with the opt-in EXPLAIN harness so it measures the production query, including ranking.
    public static func statement(_ query: SearchQuery?, orgs: Set<UUID>, principal: PackagePrincipal? = nil, limit: Int, offset: Int) -> SQLQueryString {
        let sortedOrgIDs: [UUID] = orgs.sorted { $0.uuidString < $1.uuidString }
        let organizationBinds: [any SQLExpression] = sortedOrgIDs.map { SQLBind($0) }
        let organizations: SQLList = SQLList(organizationBinds, separator: SQLRaw(", "))
        let privateAccess: SQLQueryString = principal.map { PackageAuthorization.predicate($0, required: .packageRead) }
            ?? "s.organization_id = ANY(ARRAY[\(organizations)]::uuid[])"
        let predicate: any SQLExpression = query.map { SearchPredicate(query: $0, rank: false) } as (any SQLExpression)? ?? SQLRaw("TRUE")
        let rank: any SQLExpression = query.map { SearchPredicate(query: $0, rank: true) } as (any SQLExpression)? ?? SQLRaw("0.0")
        return """
        WITH visible AS MATERIALIZED (
            SELECT p.id, p.name, s.name AS scope FROM packages p JOIN scopes s ON s.id = p.scope_id
            WHERE p.visibility = 'public' OR (\(privateAccess))
        ), candidates AS (
            SELECT p.*, r.metadata, r.version,
                COALESCE(r.metadata->>'description', '') AS description,
                COALESCE(r.metadata->'author'->>'name', '') AS author,
                COALESCE(r.metadata->'repositoryURLs', '[]'::jsonb)::text AS repositories,
                stable.version AS stable_version
            FROM visible p
            LEFT JOIN LATERAL (
                SELECT metadata, version FROM releases WHERE package_id = p.id AND NOT is_yanked
                    AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = releases.id)
                ORDER BY split_part(split_part(version, '-', 1), '.', 1)::numeric DESC,
                    split_part(split_part(version, '-', 1), '.', 2)::numeric DESC,
                    split_part(split_part(version, '-', 1), '.', 3)::numeric DESC,
                    (position('-' IN version) = 0) DESC,
                    ARRAY(SELECT CASE WHEN part ~ '^[0-9]+$'
                        THEN '0' || lpad(length(part)::text, 10, '0') || part ELSE '1' || part END
                        FROM unnest(string_to_array(substring(version FROM position('-' IN version) + 1), '.'))
                            WITH ORDINALITY AS pre(part, n) ORDER BY n) COLLATE "C" DESC
                LIMIT 1
            ) r ON true
            LEFT JOIN LATERAL (
                SELECT version FROM releases WHERE package_id = p.id AND NOT is_yanked
                    AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = releases.id) AND position('-' IN version) = 0
                ORDER BY split_part(version, '.', 1)::numeric DESC, split_part(version, '.', 2)::numeric DESC,
                    split_part(version, '.', 3)::numeric DESC LIMIT 1
            ) stable ON true
            WHERE r.version IS NOT NULL OR NOT EXISTS (
                SELECT 1 FROM releases qr JOIN release_quarantines q ON q.release_id = qr.id WHERE qr.package_id = p.id
            )
        ), matched AS MATERIALIZED (
            SELECT p.*, \(rank) AS relevance FROM candidates p WHERE \(predicate)
        ), page AS (
            SELECT * FROM matched ORDER BY relevance DESC, (scope || '.' || name) COLLATE "C" ASC
            LIMIT \(bind: limit) OFFSET \(bind: offset)
        )
        SELECT page.scope, page.name, NULLIF(page.description, '') AS summary,
            NULLIF(page.author, '') AS author, page.metadata->>'licenseURL' AS "licenseURL",
            page.stable_version AS "latestVersion", totals.total
        FROM (SELECT count(*) AS total FROM matched) totals LEFT JOIN page ON true
        ORDER BY page.relevance DESC, (page.scope || '.' || page.name) COLLATE "C" ASC
        """
    }
}

private struct SearchPredicate: SQLExpression {
    let query: SearchQuery
    let rank: Bool

    func serialize(to serializer: inout SQLSerializer) {
        serializer.write("(")
        switch query {
        case let .and(a, b), let .or(a, b):
            SearchPredicate(query: a, rank: rank).serialize(to: &serializer)
            if rank { serializer.write(" + ") }
            else if case .and = query { serializer.write(" AND ") }
            else { serializer.write(" OR ") }
            SearchPredicate(query: b, rank: rank).serialize(to: &serializer)
        case let .not(child):
            if rank { serializer.write("0.0") }
            else { serializer.write("NOT "); SearchPredicate(query: child, rank: false).serialize(to: &serializer) }
        case let .term(field, value):
            if field == .pkg {
                if rank { serializer.write("0.0") }
                else if let purl = try? SearchQuery.purl(value) {
                    serializer.write("p.scope = "); SQLBind(purl.scope).serialize(to: &serializer)
                    serializer.write(" AND p.name = "); SQLBind(purl.name).serialize(to: &serializer)
                    if let version = purl.version {
                        serializer.write(" AND EXISTS (SELECT 1 FROM releases pr WHERE pr.package_id = p.id AND NOT pr.is_yanked AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = pr.id) AND pr.version = ")
                        SQLBind(version).serialize(to: &serializer); serializer.write(")")
                    }
                } else { serializer.write("FALSE") }
            } else {
                let columns: [String]
                switch field {
                case .scope: columns = ["p.scope"]
                case .name: columns = ["p.name"]
                case .description: columns = ["p.description"]
                case .author: columns = ["p.author"]
                default: columns = ["p.scope", "p.name", "p.description", "p.author", "p.repositories"]
                }
                // Metacharacters remain literal even in fuzzy-capable fields.
                let supportsFuzzy: Bool = field == nil || field == .name || field == .description
                let containsMetacharacters: Bool = value.contains { "%_\\".contains($0) }
                let fuzzy: Bool = supportsFuzzy && !containsMetacharacters
                let deterministicRank: Bool = field == .scope || field == .author || !fuzzy
                if rank { serializer.write("GREATEST(") }
                for (index, column) in columns.enumerated() {
                    if index > 0 { serializer.write(rank ? ", " : " OR ") }
                    if rank && deterministicRank {
                        serializer.write("CASE WHEN "); serializer.write(column); serializer.write(" ILIKE ")
                        SQLBind(SearchQuery.substringPattern(value)).serialize(to: &serializer)
                        serializer.write(" ESCAPE E'\\\\' THEN 1.0 ELSE 0.0 END")
                    } else if rank {
                        serializer.write("GREATEST(similarity("); serializer.write(column); serializer.write(", ")
                        SQLBind(value.lowercased()).serialize(to: &serializer); serializer.write("), word_similarity(")
                        SQLBind(value.lowercased()).serialize(to: &serializer); serializer.write(", ")
                        serializer.write(column); serializer.write("))")
                    } else {
                        serializer.write("("); serializer.write(column); serializer.write(" ILIKE ")
                        SQLBind(SearchQuery.substringPattern(value)).serialize(to: &serializer)
                        serializer.write(" ESCAPE E'\\\\'")
                        if fuzzy {
                            serializer.write(" OR "); serializer.write(column); serializer.write(" % ")
                            SQLBind(value).serialize(to: &serializer)
                            // Whole-word fuzzy matching also finds typos inside longer descriptions.
                            serializer.write(" OR "); SQLBind(value).serialize(to: &serializer)
                            serializer.write(" <% "); serializer.write(column)
                        }
                        serializer.write(")")
                    }
                }
                if rank {
                    serializer.write(")")
                    // 유사도는 최댓값이 1이라 이름이 비슷한 패키지끼리 동점이 된다. 이름이 정확히 같으면 먼저 보여 준다.
                    if field == nil || field == .name {
                        serializer.write(" + CASE WHEN lower(p.name) = "); SQLBind(value.lowercased()).serialize(to: &serializer)
                        serializer.write(" THEN 1.0 ELSE 0.0 END")
                    }
                }
            }
        }
        serializer.write(")")
    }
}
