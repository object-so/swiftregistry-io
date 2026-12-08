import Fluent
import RegistryCore
import Vapor

struct SearchController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.get("search", use: search)
        routes.get("search", "catalog", use: catalog)
    }

    func search(_ req: Request) async throws -> Response {
        try await list(req, publicOnly: false)
    }

    func catalog(_ req: Request) async throws -> Response {
        try await list(req, publicOnly: true)
    }

    private func list(_ req: Request, publicOnly: Bool) async throws -> Response {
        try req.requireRegistryRepresentation(.json)
        let query: SearchQuery?
        let rawQuery: String = req.query[String.self, at: "q"] ?? ""
        let limit: Int
        let offset: Int
        do {
            query = publicOnly ? nil : try SearchQuery.parse(rawQuery)
            let rawLimit = req.query[String.self, at: "limit"] ?? "20"
            let rawOffset = req.query[String.self, at: "offset"] ?? "0"
            guard let l = Int(rawLimit), (1...100).contains(l) else { throw SearchQueryError("limit must be an integer from 1 to 100") }
            guard let o = Int(rawOffset), o >= 0 else { throw SearchQueryError("offset must be a nonnegative integer") }
            limit = l; offset = o
        } catch let error as SearchQueryError {
            var problem = RegistryProblem.badRequest(detail: error.description, instance: req.url.path)
            problem.type = RegistryProblem.invalidReadRequestType
            throw RegistryAbort(problem)
        }
        let page: PackageSearchPage
        do {
            if publicOnly {
                page = try await FluentPackageSearch(database: req.db).publicCatalog(limit: limit, offset: offset)
            } else if let query {
                page = try await FluentPackageSearch(database: req.db).search(query,
                    principal: req.readIdentity?.principal, limit: limit, offset: offset)
            } else { page = PackageSearchPage(results: [], total: 0) }
        } catch {
            throw RegistryAbort(.serviceUnavailable(detail: "search temporarily unavailable", instance: req.url.path))
        }
        let base = try req.registryBaseURL()
        let results: [SearchBody.Result] = page.results.map { row -> SearchBody.Result in
            let identity: String = row.scope + "." + row.name
            let url: String = RegistryURLBuilder.packageURL(base: base, scope: row.scope, name: row.name)
            return SearchBody.Result(identity: identity, summary: row.summary,
                latestVersion: row.latestVersion, author: row.author, licenseURL: row.licenseURL,
                url: url)
        }
        let body: SearchBody = SearchBody(results: results, total: page.total, offset: offset, limit: limit)
        let response: Response = try RegistryResponseFactory.json(body)
        response.headers.replaceOrAdd(name: .cacheControl, value: ReadCachePolicy.publicPackage)
        if offset < page.total, limit < page.total - offset {
            var links = LinkHeaderBuilder()
            for (relation, targetOffset) in [("first", 0), ("next", offset + limit), ("last", (page.total - 1) / limit * limit)] {
                var target = URLComponents()
                target.path = publicOnly ? "/search/catalog" : "/search"
                target.queryItems = (publicOnly ? [] : [URLQueryItem(name: "q", value: rawQuery)]) + [
                    URLQueryItem(name: "limit", value: String(limit)),
                    URLQueryItem(name: "offset", value: String(targetOffset)),
                ]
                if let url = target.string {
                    links.add(url: url.replacingOccurrences(of: "+", with: "%2B"), rel: relation)
                }
            }
            if let value = links.headerValue {
                response.headers.replaceOrAdd(name: .link, value: value)
            }
        }
        return response
    }
}

struct SearchBody: Content {
    struct Result: Content {
        let identity: String
        let summary: String?
        let latestVersion: String?
        let author: String?
        let licenseURL: String?
        let url: String?
    }
    let results: [Result]
    let total: Int
    let offset: Int
    let limit: Int
}
