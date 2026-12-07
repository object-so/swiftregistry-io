import AsyncHTTPClient
import Foundation
import NIOCore
import RegistryCore

public struct HTTPOSVClient: OSVQuerying {
    public init() {}
    private struct Query: Encodable {
        struct Package: Encodable { let name: String; let ecosystem = "GIT" }
        let package: Package
        let version: String
        var page_token: String?
    }
    private struct Batch: Encodable { let queries: [Query] }
    private struct Result: Decodable {
        struct Reference: Decodable { let id: String }
        let vulns: [Reference]?
        let next_page_token: String?
    }
    private struct Results: Decodable { let results: [Result] }
    private struct Record: Decodable {
        struct Severity: Decodable { let type: String; let score: String }
        let id: String
        let summary: String?
        let severity: [Severity]?
    }
    private func request(path: String, body: Data?, client: HTTPClient, deadline: NIODeadline = .now() + .seconds(10)) async throws -> Data {
        var request = HTTPClientRequest(url: "https://api.osv.dev/v1/" + path)
        if let body {
            request.method = .POST
            request.headers.add(name: "Content-Type", value: "application/json")
            request.body = .bytes(body)
        }
        let response = try await client.execute(request, deadline: deadline)
        let bytes = try await response.body.collect(upTo: 1_048_576)
        guard response.status == .ok else { throw OSVFailure.unavailable }
        return Data(bytes.readableBytesView)
    }
    private static func makeClient() -> HTTPClient {
        var configuration = HTTPClient.Configuration()
        configuration.redirectConfiguration = .disallow
        configuration.timeout = .init(connect: .seconds(10), read: .seconds(10))
        return HTTPClient(configuration: configuration)
    }

    public func query(_ dependencies: [OSVDependency]) async throws -> [[OSVVulnerability]] {
        guard !dependencies.isEmpty, dependencies.count <= 100 else { throw OSVFailure.invalidResponse }
        let client = Self.makeClient()
        do {
            var output = Array(repeating: [OSVVulnerability](), count: dependencies.count)
            var queries = dependencies.map { Query(package: .init(name: $0.url), version: $0.version) }
            var indexes = Array(dependencies.indices)
            var seenPages = Set<String>()
            while !queries.isEmpty {
                let data = try await request(path: "querybatch", body: JSONEncoder().encode(Batch(queries: queries)), client: client)
                let results = try JSONDecoder().decode(Results.self, from: data).results
                guard results.count == queries.count else { throw OSVFailure.invalidResponse }
                var nextQueries: [Query] = [], nextIndexes: [Int] = []
                for (index, result) in results.enumerated() {
                    for reference in result.vulns ?? [] {
                        guard !reference.id.isEmpty, reference.id.utf8.count <= 200,
                              reference.id.utf8.allSatisfy({ $0 == 45 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else {
                            throw OSVFailure.invalidResponse
                        }
                        // querybatch returns IDs only. Fetch the full record instead of inventing summary/severity.
                        let data = try await request(path: "vulns/" + reference.id, body: nil, client: client)
                        let record = try JSONDecoder().decode(Record.self, from: data)
                        guard record.id == reference.id else { throw OSVFailure.invalidResponse }
                        output[indexes[index]].append(.init(id: record.id, summary: record.summary ?? record.id,
                            severity: record.severity?.map { $0.type + ": " + $0.score }.joined(separator: "; ").nilIfEmpty ?? "unknown"))
                    }
                    if let page = result.next_page_token, !page.isEmpty {
                        guard seenPages.insert("\(indexes[index]):\(page)").inserted else { throw OSVFailure.invalidResponse }
                        var query = queries[index]; query.page_token = page
                        nextQueries.append(query); nextIndexes.append(indexes[index])
                    }
                }
                queries = nextQueries; indexes = nextIndexes
            }
            try await client.shutdown()
            return output
        } catch {
            try? await client.shutdown()
            throw OSVFailure.unavailable
        }
    }
}
extension HTTPOSVClient: CandidateAdvisoryScanning {
    private struct CandidateQuery: Encodable {
        struct Package: Encodable { let purl: String }
        let package: Package
        var page_token: String?
    }

    func scan(packageURLs: [String]) async throws -> CandidateAdvisorySnapshot {
        guard (1...1000).contains(packageURLs.count) else { throw OSVFailure.invalidResponse }
        struct CandidateBatch: Encodable { let queries: [CandidateQuery] }
        let client = Self.makeClient()
        let deadline: NIODeadline = .now() + .seconds(20)
        do {
            var identifiers = Set<String>()
            var remaining = 32
            for start in stride(from: 0, to: packageURLs.count, by: 100) {
                var queries = packageURLs[start..<min(start + 100, packageURLs.count)]
                    .map { CandidateQuery(package: .init(purl: $0)) }
                var seen = Set<String>()
                while !queries.isEmpty {
                    try Task.checkCancellation()
                    guard remaining > 0 else { throw OSVFailure.invalidResponse }
                    remaining -= 1
                    let bytes = try await request(path: "querybatch", body: JSONEncoder().encode(CandidateBatch(queries: queries)),
                        client: client, deadline: deadline)
                    let page = try JSONDecoder().decode(Results.self, from: bytes).results
                    guard page.count == queries.count else { throw OSVFailure.invalidResponse }
                    var next: [CandidateQuery] = []
                    for (query, result) in zip(queries, page) {
                        for finding in result.vulns ?? [] {
                            guard !finding.id.isEmpty, finding.id.utf8.count <= 200,
                                  finding.id.utf8.allSatisfy({ $0 == 45 || $0 == 95 || (48...57).contains($0) ||
                                      (65...90).contains($0) || (97...122).contains($0) })
                            else { throw OSVFailure.invalidResponse }
                            identifiers.insert(finding.id)
                            guard identifiers.count <= 10000 else { throw OSVFailure.invalidResponse }
                        }
                        if let token = result.next_page_token, !token.isEmpty {
                            guard token.utf8.count <= 4096, seen.insert(query.package.purl + "\0" + token).inserted
                            else { throw OSVFailure.invalidResponse }
                            var cursor = query
                            cursor.page_token = token
                            next.append(cursor)
                        }
                    }
                    queries = next
                }
            }
            try await client.shutdown()
            return CandidateAdvisorySnapshot(identifiers: identifiers, dataUpdatedAt: nil)
        } catch {
            try? await client.shutdown()
            throw error
        }
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
