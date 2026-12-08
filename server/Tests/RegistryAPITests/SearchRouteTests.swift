import XCTVapor
import RegistryCore
@testable import RegistryAPI

final class SearchRouteTests: XCTestCase {
    private func withApp(_ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            RegistryRouting.installProblemRenderer(app)
            try configureRegistryRateLimiting(app, settings: .init(anonymous: 10, authenticated: 20, windowSeconds: 60))
            try routes(app)
            app.registryBaseURL = "https://registry.test"
            try await body(app)
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }
    func testEmptySearchNegotiationAndCache() async throws {
        let headerCases: [HTTPHeaders] = [[:], ["Accept": "application/json"], ["Accept": "application/vnd.swift.registry.v1+json"], ["Authorization": "Bearer invalid"]]
        for headers in headerCases {
            try await withApp { app in
                try await app.test(.GET, "search", headers: headers) { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(res.headers.first(name: "Content-Version"), "1")
                    let body = try res.content.decode(SearchBody.self)
                    XCTAssertEqual(body.total, 0); XCTAssertTrue(body.results.isEmpty)
                    XCTAssertEqual(body.offset, 0); XCTAssertEqual(body.limit, 20)
                    let credentialed: Bool = headers.contains(name: .authorization)
                    let expectedCache: String = credentialed ? "private, no-store" : "public, no-cache, must-revalidate"
                    let vary: String = res.headers[.vary].joined(separator: ",").lowercased()
                    XCTAssertEqual(res.headers.first(name: .cacheControl), expectedCache)
                    XCTAssertTrue(vary.contains("authorization"))
                }
            }
        }
    }
    func testInvalidSearchParametersReturnDetailedProblems() async throws {
        let oversizedValue: String = String(repeating: "a", count: 257)
        let tooManyTokens: [String] = Array(repeating: "x", count: 33)
        let tooManyOperators: [String] = Array(repeating: "NOT", count: 17)
        let tokenQuery: String = "q=" + tooManyTokens.joined(separator: "%20")
        let operatorTerms: String = tooManyOperators.joined(separator: "%20")
        let operatorQuery: String = "q=" + operatorTerms + "%20x"
        let invalidQueries: [String] = [
            "limit=0", "limit=101", "limit=bad", "offset=-1", "offset=bad",
            "q=unknown:value", "q=x%20OR", "q=%22unclosed",
            "q=" + oversizedValue, tokenQuery, operatorQuery,
        ]
        for query in invalidQueries {
            try await withApp { app in
                try await app.test(.GET, "search?" + query) { res async throws in
                    XCTAssertEqual(res.status, .badRequest, query)
                    XCTAssertEqual(res.headers.first(name: .contentType), "application/problem+json")
                    let problemData: Data = Data(res.body.readableBytesView)
                    let problem: RegistryProblem = try JSONDecoder().decode(RegistryProblem.self, from: problemData)
                    XCTAssertEqual(res.headers.first(name: "Content-Version"), "1", query)
                    XCTAssertEqual(problem.type, RegistryProblem.invalidReadRequestType, query)
                    XCTAssertFalse(problem.detail?.isEmpty ?? true)
                }
            }
        }
    }
    func testSearchRateLimitHasRetryAfterAndSeparateBudget() async throws {
        try await withApp { app in
            for _ in 0..<2 {
                try await app.test(.GET, "search") { res async in XCTAssertEqual(res.status, .ok) }
            }
            try await app.test(.GET, "search") { res async in
                XCTAssertEqual(res.status, .tooManyRequests)
                let retryHeader: String = res.headers.first(name: "Retry-After") ?? "0"
                let retryAfter: Int = Int(retryHeader) ?? 0
                XCTAssertGreaterThan(retryAfter, 0)
            }
            try await app.test(.GET, "search/catalog") { res async in XCTAssertEqual(res.status, .tooManyRequests) }
            try await app.test(.GET, "availability") { res async in XCTAssertEqual(res.status, .ok) }
        }
    }
    func testSearchRejectsUnsupportedVersion() async throws {
        try await withApp { app in
            try await app.test(.GET, "search", headers: ["Accept": "application/vnd.swift.registry.v2+json"]) { res async in
                XCTAssertEqual(res.status, .unsupportedMediaType)
            }
        }
    }
}
