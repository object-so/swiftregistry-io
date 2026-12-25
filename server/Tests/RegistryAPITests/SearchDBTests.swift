import Fluent
import FluentPostgresDriver
import RegistryCore
import RegistryTestSupport
import SQLKit
import XCTVapor
@testable import RegistryAPI

/// Destructive migrations are confined to the caller's disposable integration database.
final class SearchDBTests: XCTestCase {
    private func withDB(_ body: (Application, UUID, UUID) async throws -> Void) async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"], !url.isEmpty else {
            throw XCTSkip("Requires disposable Postgres: RUN_DB_INTEGRATION_TESTS=1 and DATABASE_URL")
        }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url)), as: .psql)
            app.migrations.add(CreateBootstrap())
            app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let a = try Organization(name: "Search A", slug: "search-a")
            let b = try Organization(name: "Search B", slug: "search-b")
            try await a.create(on: app.db); try await b.create(on: app.db)
            let org = try a.requireID(), other = try b.requireID()
            let user = User(email: "search-owner@fixture.invalid", name: "Search reader")
            try await user.create(on: app.db)
            let userID = try user.requireID()
            try await Membership(userID: userID, organizationID: org, role: .owner).create(on: app.db)
            let hasher = try TokenHasher(pepper: "search-fixture")
            let token = try Token(organizationID: org, userID: userID, name: "search", tokenHash: hasher.hash("search-reader"), scopes: [.read])
            try await token.create(on: app.db)
            app.publishAuthenticatorFactory = { req in PublishTokenAuthenticator(db: req.db, hasher: hasher, envToken: nil) }
            app.registryBaseURL = "https://registry.test"
            RegistryRouting.installProblemRenderer(app)
            try routes(app)
            try await body(app, org, other)
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
        try await app.autoRevert()
        try await app.asyncShutdown()
    }
    @discardableResult
    private func seed(_ app: Application, org: UUID, scope: String, name: String, visibility: PackageVisibility = .public,
                      versions: [String] = ["1.0.0"], description: String = "networking", author: String = "Mona Lisa") async throws -> UUID {
        let scopeRow: PackageScope
        if let existing = try await PackageScope.query(on: app.db).filter(\.$name == scope).first() { scopeRow = existing }
        else {
            scopeRow = PackageScope(organizationID: org, scope: try Scope(scope))
            try await scopeRow.create(on: app.db)
        }
        let package = Package(scopeID: try scopeRow.requireID(), name: try PackageName(name), visibility: visibility)
        try await package.create(on: app.db)
        let id = try package.requireID()
        if let token = try await Token.query(on: app.db).filter(\.$organization.$id == org).first() {
            try await TokenPackageAccess(organizationID: org, scopeID: scopeRow.requireID(), packageID: id,
                                         tokenID: token.requireID(), permission: .read).create(on: app.db)
        }
        let sql = try XCTUnwrap(app.db as? any SQLDatabase)
        let metadataObject: [String: Any] = [
            "description": description, "author": ["name": author],
            "licenseURL": "https://example.com/LICENSE", "repositoryURLs": ["https://example.com/repository"]
        ]
        let metadataData: Data = try JSONSerialization.data(withJSONObject: metadataObject)
        let metadata: String = String(decoding: metadataData, as: UTF8.self)
        for version in versions {
            let release = Release(packageID: id, version: try SemanticVersion(version))
            try await release.create(on: app.db)
            let releaseID = try release.requireID()
            try await sql.raw("UPDATE releases SET metadata = \(bind: metadata)::jsonb, metadata_raw = \(bind: metadata) WHERE id = \(bind: releaseID)").run()
        }
        return id
    }
    private func search(_ app: Application, _ text: String, orgs: Set<UUID> = [], limit: Int = 20, offset: Int = 0) async throws -> PackageSearchPage {
        let query: SearchQuery? = try SearchQuery.parse(text)
        let searcher: FluentPackageSearch = FluentPackageSearch(database: app.db)
        return try await searcher.search(query, authorizedOrgIDs: orgs, limit: limit, offset: offset)
    }
    private func identities(_ page: PackageSearchPage) -> [String] { page.results.map { $0.scope + "." + $0.name } }

    func testSearchVisibilityAndUniqueTotalThroughReadIdentity() async throws {
        try await withDB { app, org, other in
            try await self.seed(app, org: org, scope: "apple", name: "public", versions: ["1.0.0", "2.0.0", "3.0.0"])
            try await self.seed(app, org: org, scope: "apple", name: "private", visibility: .private)
            try await self.seed(app, org: other, scope: "other", name: "private", visibility: .private)
            for authorized in [false, true] {
                let headers: HTTPHeaders = authorized ? ["Authorization": "Bearer search-reader"] : [:]
                try await app.test(.GET, "search/catalog?limit=1", headers: headers) { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let catalog = try res.content.decode(SearchBody.self)
                    XCTAssertEqual(catalog.total, 1)
                    XCTAssertEqual(catalog.results.map(\.identity), ["apple.public"])
                    XCTAssertNil(res.headers.first(name: .link))
                }
                try await app.test(.GET, "search?q=networking", headers: headers) { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                    let page = try res.content.decode(SearchBody.self)
                    let expectedTotal: Int = authorized ? 2 : 1
                    let expectedIdentities: Set<String> = authorized ? ["apple.public", "apple.private"] : ["apple.public"]
                    let actualIdentities: Set<String> = Set(page.results.map(\.identity))
                    XCTAssertEqual(page.total, expectedTotal)
                    XCTAssertEqual(actualIdentities, expectedIdentities)
                    XCTAssertEqual(page.results.count, page.total)
                    XCTAssertEqual(page.results.first { $0.identity == "apple.public" }?.latestVersion, "3.0.0")
                    XCTAssertEqual(page.results.first?.licenseURL, "https://example.com/LICENSE")
                    let allURLsMatch: Bool = page.results.allSatisfy { result in
                        let path: String = result.identity.replacingOccurrences(of: ".", with: "/")
                        let expectedURL: String = "https://registry.test/" + path
                        return result.url == expectedURL
                    }
                    XCTAssertTrue(allURLsMatch)
                }
            }
        }
    }
    func testFuzzyOnlyFreeNameDescriptionAndDeterministicQualifiers() async throws {
        try await withDB { app, org, _ in
            try await self.seed(app, org: org, scope: "networking", name: "networking", description: "A networking library for Swift applications", author: "Networking")
            for text in ["netwrking", "name:netwrking", "description:netwrking", "scope:WORK", "author:WORK"] {
                let page = try await self.search(app, text)
                XCTAssertEqual(page.total, 1, text)
            }
            for text in ["scope:netwrking", "author:netwrking"] {
                let page = try await self.search(app, text)
                XCTAssertEqual(page.total, 0, text)
            }
        }
    }
    func testExactPackageNameRanksBeforePackagesThatOnlyShareTheScope() async throws {
        try await withDB { app, org, _ in
            for name in ["example-client", "example-server", "public-registry-smoke"] {
                try await self.seed(app, org: org, scope: "registry-public-smoke", name: name)
            }
            for text in ["public-registry-smoke", "Public-Registry-Smoke", "name:public-registry-smoke"] {
                let page = try await self.search(app, text)
                XCTAssertEqual(page.results.first?.name, "public-registry-smoke", text)
            }
            let shared = try await self.search(app, "public-registry-smoke")
            XCTAssertEqual(shared.total, 3)
        }
    }
    func testLatestNonYankedMetadataAndPurlVersion() async throws {
        try await withDB { app, org, _ in
            let versions: [String] = ["2.0.0", "10.0.0", "11.0.0-beta.2", "11.0.0-beta.10", "12.0.0"]
            let id = try await self.seed(app, org: org, scope: "mona", name: "tool", versions: versions)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let old = #"{"description":"obsolete"}"#
            let newest = #"{"description":"currentunique"}"#
            try await sql.raw("UPDATE releases SET metadata = \(bind: old)::jsonb, metadata_raw = \(bind: old) WHERE package_id = \(bind: id)").run()
            try await sql.raw("UPDATE releases SET metadata = \(bind: newest)::jsonb, metadata_raw = \(bind: newest) WHERE package_id = \(bind: id) AND version = '11.0.0-beta.10'").run()
            try await sql.raw("UPDATE releases SET is_yanked = true WHERE package_id = \(bind: id) AND version = '12.0.0'").run()
            let latest = try await self.search(app, "description:currentunique")
            XCTAssertEqual(latest.total, 1); XCTAssertEqual(latest.results.first?.latestVersion, "10.0.0")
            let oldPage = try await self.search(app, "description:obsolete")
            XCTAssertEqual(oldPage.total, 0)
            for text in ["pkg:swift/Mona/Tool", "pkg:swift/mona/tool@2.0.0"] {
                let page = try await self.search(app, text); XCTAssertEqual(page.total, 1)
            }
            for text in ["pkg:swift/mona/tool@12.0.0", "pkg:swift/mona/tool@99.0.0", "pkg:swift/mona/tools"] {
                let page = try await self.search(app, text); XCTAssertEqual(page.total, 0)
            }
        }
    }
    func testQuarantinedReleasesDoNotAppearInSearch() async throws {
        try await withDB { app, org, _ in
            let id = try await self.seed(app, org: org, scope: "mona", name: "tool", versions: ["1.0.0", "2.0.0"])
            let release = try await Release.query(on: app.db).filter(\.$package.$id == id).filter(\.$version == "2.0.0").first()
            let releaseID = try XCTUnwrap(release).requireID()
            let manifest = "// swift-tools-version:5.7\n"
            try await ManifestDocument(releaseID: releaseID, swiftToolsVersion: nil, filename: "Package.swift",
                                       content: manifest, isDefault: true).create(on: app.db)
            let checksum = String(repeating: "a", count: 64)
            let key = "archives/\(releaseID).zip"
            try await Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: checksum, byteSize: 128,
                               storageKey: key).create(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("""
                INSERT INTO release_quarantines (release_id, created_at)
                SELECT id, now() FROM releases WHERE package_id = \(bind: id) AND version = '2.0.0'
            """).run()
            let query = FluentPackageQuery(database: app.db)
            let listing = try await query.listReleases(scope: "mona", name: "tool", authorization: .anonymous)
            XCTAssertEqual(listing.releases.map { $0.version.precedenceDescription }, ["1.0.0"])
            XCTAssertEqual(listing.latestVersion?.precedenceDescription, "1.0.0")
            let reads: [() async throws -> Void] = [
                { _ = try await query.release(scope: "mona", name: "tool", version: "2.0.0", authorization: .anonymous) },
                { _ = try await query.manifests(scope: "mona", name: "tool", version: "2.0.0", authorization: .anonymous) },
                { _ = try await query.sourceArchive(scope: "mona", name: "tool", version: "2.0.0", authorization: .anonymous) },
            ]
            for read in reads {
                do {
                    try await read()
                    XCTFail("Quarantined release was readable")
                } catch RegistryReadError.versionNotFound {}
            }
            let fallback = try await self.search(app, "pkg:swift/mona/tool")
            XCTAssertEqual(fallback.results.first?.latestVersion, "1.0.0")
            let version = try await self.search(app, "pkg:swift/mona/tool@2.0.0")
            XCTAssertEqual(version.total, 0)
            try await sql.raw("""
                INSERT INTO release_quarantines (release_id, created_at)
                SELECT id, now() FROM releases WHERE package_id = \(bind: id) AND version = '1.0.0'
            """).run()
            let hidden = try await self.search(app, "pkg:swift/mona/tool")
            XCTAssertEqual(hidden.total, 0)
            try await sql.raw("""
                DELETE FROM release_quarantines WHERE release_id IN (
                    SELECT id FROM releases WHERE package_id = \(bind: id) AND version = '2.0.0'
                )
            """).run()
            let restored = try await self.search(app, "pkg:swift/mona/tool")
            XCTAssertEqual(restored.results.first?.latestVersion, "2.0.0")
            let exact = try await self.search(app, "pkg:swift/mona/tool@2.0.0")
            XCTAssertEqual(exact.total, 1)
            let visible = try await query.listReleases(scope: "mona", name: "tool", authorization: .anonymous)
            XCTAssertEqual(visible.releases.map { $0.version.precedenceDescription }, ["2.0.0"])
            XCTAssertEqual(visible.latestVersion?.precedenceDescription, "2.0.0")
            let detail = try await query.release(scope: "mona", name: "tool", version: "2.0.0", authorization: .anonymous)
            XCTAssertEqual(detail.version.precedenceDescription, "2.0.0")
            XCTAssertEqual(detail.resources.first?.checksum, checksum)
            let documents = try await query.manifests(scope: "mona", name: "tool", version: "2.0.0", authorization: .anonymous)
            XCTAssertEqual(documents.defaultManifest.text, manifest)
            let archive = try await query.sourceArchive(scope: "mona", name: "tool", version: "2.0.0", authorization: .anonymous)
            XCTAssertEqual(archive.storageKey, key)
            XCTAssertEqual(archive.checksum, checksum)
        }
    }

    func testDeterministicPaginationHasNoGapsOrOverlaps() async throws {
        try await withDB { app, org, _ in
            for scope in ["vapor", "apple"] {
                for name in ["b", "a", "c"] { try await self.seed(app, org: org, scope: scope, name: name) }
            }
            let whole = try await self.search(app, "description:networking")
            XCTAssertEqual(whole.total, 6)
            let expectedIdentities: [String] = ["apple.a", "apple.b", "apple.c", "vapor.a", "vapor.b", "vapor.c"]
            let wholeIdentities: [String] = self.identities(whole)
            XCTAssertEqual(wholeIdentities, expectedIdentities)
            var pages: [String] = []
            for offset in stride(from: 0, to: 8, by: 2) {
                let page = try await self.search(app, "description:networking", limit: 2, offset: offset)
                XCTAssertEqual(page.total, 6); pages += self.identities(page)
            }
            XCTAssertEqual(pages, self.identities(whole)); XCTAssertEqual(Set(pages).count, 6)
            for offset in [0, 2, 4] {
                let path = "search?q=description:networking%20OR%20name:a&limit=2&offset=\(offset)"
                try await app.test(.GET, path) { res async throws in
                    let body = try res.content.decode(SearchBody.self)
                    XCTAssertEqual(body.total, 6)
                    XCTAssertEqual(body.offset, offset)
                    let link = res.headers.first(name: .link)
                    if offset == 4 {
                        XCTAssertNil(link)
                    } else {
                        let query = "/search?q=description:networking%20OR%20name:a&limit=2&offset="
                        XCTAssertEqual(link, "<\(query)0>; rel=\"first\", <\(query)\(offset + 2)>; rel=\"next\", <\(query)4>; rel=\"last\"")
                    }
                }
            }
            let scoped = try await self.search(app, "networking scope:apple OR scope:vapor NOT name:c")
            XCTAssertEqual(scoped.total, 4)
        }
    }
    func testLiteralLIKEAndInjectionCannotWidenResults() async throws {
        try await withDB { app, org, _ in
            try await self.seed(app, org: org, scope: "literal", name: "tool", description: "100% under_score back\\slash")
            try await self.seed(app, org: org, scope: "control", name: "other", description: "ordinary text")
            for literal in ["%", "_", "\\"] {
                let page = try await self.search(app, "description:" + literal)
                XCTAssertEqual(self.identities(page), ["literal.tool"])
            }
            let injection = try await self.search(app, #"name:"' OR 1=1 --""#)
            XCTAssertEqual(injection.total, 0)
            let intact = try await Package.query(on: app.db).count(); XCTAssertEqual(intact, 2)
        }
    }
    func testSearchMigrationIsRepeatableAndRevertsOnlyOwnedIndexes() async throws {
        try await withDB { app, _, _ in
            let migration = AddPackageSearch()
            try await migration.prepare(on: app.db); try await migration.prepare(on: app.db)
            try await migration.revert(on: app.db); try await migration.revert(on: app.db)
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            let row = try await sql.raw("SELECT count(*) AS count FROM pg_indexes WHERE indexname IN ('packages_search_name_trgm', 'scopes_search_name_trgm', 'releases_search_description_trgm', 'releases_search_package_live')").first()
            XCTAssertEqual(try row?.decode(column: "count", as: Int.self), 0)
            let ext = try await sql.raw("SELECT count(*) AS count FROM pg_extension WHERE extname = 'pg_trgm'").first()
            XCTAssertEqual(try ext?.decode(column: "count", as: Int.self), 1)
            try await migration.prepare(on: app.db)
        }
    }

    /// Opt-in only: 10k packages / 100k versions, isolated by withDB and removed by autoRevert.
    func testSearchPerformanceExplainAndP95() async throws {
        guard ProcessInfo.processInfo.environment["RUN_SEARCH_PERF"] == "1" else {
            throw XCTSkip("Set RUN_SEARCH_PERF=1 with disposable integration Postgres")
        }
        try await withDB { app, org, _ in
            let scope = PackageScope(organizationID: org, scope: try Scope("perf"))
            try await scope.create(on: app.db)
            let scopeID = try scope.requireID()
            let sql = try XCTUnwrap(app.db as? any SQLDatabase)
            try await sql.raw("""
                INSERT INTO packages (id, scope_id, name, visibility)
                SELECT gen_random_uuid(), \(bind: scopeID), 'package' || n, 'public' FROM generate_series(1,10000) n
                """).run()
            let metadata = #"{"description":"networking","author":{"name":"Perf"}}"#
            try await sql.raw("""
                INSERT INTO releases (id, package_id, version, is_yanked, metadata, metadata_raw)
                SELECT gen_random_uuid(), p.id, n || '.0.0', false, \(bind: metadata)::jsonb, \(bind: metadata)
                FROM packages p CROSS JOIN generate_series(1,10) n WHERE p.scope_id = \(bind: scopeID)
                """).run()
            try await sql.raw("ANALYZE packages").run(); try await sql.raw("ANALYZE releases").run()
            let counts = try await sql.raw("SELECT (SELECT count(*) FROM packages) AS packages, (SELECT count(*) FROM releases) AS releases").first()
            XCTAssertEqual(try counts?.decode(column: "packages", as: Int.self), 10000)
            XCTAssertEqual(try counts?.decode(column: "releases", as: Int.self), 100000)
            let query = try XCTUnwrap(SearchQuery.parse("networking"))
            let statement = FluentPackageSearch.statement(query, orgs: [], limit: 20, offset: 0)
            let plan = try await sql.raw("EXPLAIN (ANALYZE, BUFFERS) \(statement)").all()
            for row in plan { print(try row.decode(column: "QUERY PLAN", as: String.self)) }
            var durations: [Double] = []
            for _ in 0..<30 {
                let start = DispatchTime.now().uptimeNanoseconds
                let page = try await self.search(app, "networking")
                XCTAssertEqual(page.total, 10000); XCTAssertEqual(page.results.count, 20)
                let elapsedNanoseconds: UInt64 = DispatchTime.now().uptimeNanoseconds - start
                let elapsedMilliseconds: Double = Double(elapsedNanoseconds) / 1_000_000
                durations.append(elapsedMilliseconds)
            }
            durations.sort()
            let percentilePosition: Double = Double(durations.count) * 0.95
            let percentileIndex: Int = Int(ceil(percentilePosition)) - 1
            let p95: Double = durations[percentileIndex]
            print("SEARCH_PERF packages=10000 versions=100000 samples=30 p95_ms=\(p95)")
        }
    }
}
