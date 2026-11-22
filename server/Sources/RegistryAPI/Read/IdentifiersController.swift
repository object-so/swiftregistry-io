import Vapor
import RegistryCore

/// SE-0292 §4.5 식별자 역조회: `GET /identifiers?url=<repository-url>`.
///
/// 저장소 URL을 ``RepositoryURL`` canonical로 정규화해 매핑된 패키지 식별자(`scope.name`)를 찾는다
/// (2차 정규화기 없음 — `https://github.com/x/y`와 `…/y.git`·대문자 호스트가 동일 매칭). `url` 쿼리
/// 부재 → 400, 매칭 없음 → 404. 조회기는 PR3과 동일하게 `Request` 편의 프로퍼티로 주입된다.
struct IdentifiersController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.get("identifiers", use: lookup)
    }

    func lookup(_ req: Request) async throws -> Response {
        try req.requireRegistryRepresentation(.json)

        guard let url = req.query[String.self, at: "url"], !url.isEmpty else {
            throw RegistryAbort(RegistryReadError.missingURLParameter, instance: req.url.path)
        }

        let result: IdentifiersResult
        do {
            result = try await req.packageQuery.findIdentifiers(url: url, authorization: req.readAuthorization)
        } catch let error as RegistryReadError {
            throw RegistryAbort(error, instance: req.url.path)   // .invalidURL → 400, .identifierNotFound → 404
        }

        let body = IdentifiersBody(identifiers: result.identifiers.map(\.value))
        let response = try RegistryResponseFactory.json(body)
        // url→식별자 매핑은 publish/이전으로 바뀔 수 있으므로 짧은 캐시(immutable 아님).
        response.headers.replaceOrAdd(name: .cacheControl, value: ReadCachePolicy.publicPackage)
        return response
    }
}
