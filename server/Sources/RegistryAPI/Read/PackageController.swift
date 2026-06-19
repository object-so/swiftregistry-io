import Vapor
import RegistryCore

/// SE-0292 읽기 라우트 컬렉션:
/// - `GET /{scope}/{name}` — §4.1 릴리스 목록(버전 키 OBJECT).
/// - `GET /{scope}/{name}/{version}` — §4.2 릴리스 메타데이터.
///
/// **반드시** ``RegistryRouting/group(_:)`` 결과(협상 미들웨어 포함)에 등록한다 — 그래야 성공 응답에
/// `Content-Version`이 스탬프된다. 조회기(`any PackageQuery`)와 base URL은 `Request` 편의 프로퍼티로
/// 주입되어(운영 Fluent / 테스트 인메모리, 운영 env / 테스트 고정값) 라우트는 DB·base를 모른다.
struct PackageController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.get(":scope", ":name", use: listReleases)
        routes.get(":scope", ":name", ":version", use: releaseMetadata)
    }

    /// 마지막 경로 세그먼트의 선택적 `.json` 표현 확장자를 제거한다(SE-0292 §3.5). scope/name 문법에
    /// `.`이 없으므로 `.json`은 명확히 확장자다(name·scope 세그먼트용). version 세그먼트는 모호할 수
    /// 있어(예: `1.0.0-alpha.json`) 핸들러가 try-raw-then-fallback으로 처리한다.
    static func strippingJSONExtension(_ segment: String) -> String {
        segment.hasSuffix(".json") ? String(segment.dropLast(".json".count)) : segment
    }

    // MARK: - §4.1 GET /{scope}/{name}

    /// 한 패키지의 모든 릴리스를 버전 키 OBJECT로 렌더한다. yanked 행도 유지하되 inline `problem`(410)을
    /// 달고, latest-version Link만 emit한다(목록은 MUTABLE → 짧은 revalidation 캐시).
    func listReleases(_ req: Request) async throws -> Response {
        try req.requireRegistryRepresentation(.json)
        let scope = try req.parameters.require("scope")
        // SE-0292: 클라이언트는 JSON 엔드포인트 경로에 `.json` 표현 확장자를 붙일 수 있다(name에 `.`은
        // 문법상 없으므로 명확히 확장자다). 검증 전에 제거.
        let name = Self.strippingJSONExtension(try req.parameters.require("name"))

        let result: ReleaseListResult
        do {
            result = try await req.packageQuery.listReleases(scope: scope, name: name)
        } catch let error as RegistryReadError {
            throw RegistryAbort(error, instance: req.url.path)
        }

        let base = try req.registryBaseURL()
        // 데이터 계층이 준 newest-first(precedence 내림차순) 순서를 보존한다(정렬 배열 → 동적 키 인코딩).
        let entries: [(version: String, entry: ReleaseListEntry)] = result.releases.map { item in
            let version = item.version.precedenceDescription
            let url = RegistryURLBuilder.releaseURL(base: base, scope: result.scope, name: result.name, version: version)
            return (version, ReleaseListEntry(
                url: url,
                problem: item.isYanked
                    ? InlineProblem.gone(detail: "this release was removed from the registry")
                    : nil
            ))
        }

        let response = try RegistryResponseFactory.releaseList(entries)

        // Link: latest-version만(§4.1). 전부 yanked면 latestVersion == nil → Link 생략.
        var links = LinkHeaderBuilder()
        if let latest = result.latestVersion {
            links.add(
                url: RegistryURLBuilder.releaseURL(base: base, scope: result.scope, name: result.name, version: latest.precedenceDescription),
                rel: "latest-version"
            )
        }
        if let value = links.headerValue {
            response.headers.replaceOrAdd(name: .link, value: value)
        }

        // 목록은 publish/yank로 바뀌므로 MUTABLE — immutable 금지, 짧은 revalidation만.
        response.headers.replaceOrAdd(name: .cacheControl, value: "public, max-age=60")
        return response
    }

    // MARK: - §4.2 GET /{scope}/{name}/{version}

    /// 한 릴리스의 메타데이터를 렌더한다. yanked면 410 Gone(본문 없음). 비-yanked면 immutable 캐시,
    /// 소스 아카이브 digest가 있으면 `Digest: sha-256=<base64>`, 그리고 latest/successor/predecessor Link.
    func releaseMetadata(_ req: Request) async throws -> Response {
        let scope = try req.parameters.require("scope")
        let name = try req.parameters.require("name")
        let rawVersion = try req.parameters.require("version")

        // `.zip` 표현은 소스 아카이브 다운로드 엔드포인트(§4.4)의 것 — 이 메타데이터 라우트가 소유하지
        // 않는다. Accept와 무관하게 처리하며, 아직 미구현(PR5)이므로 404(잘못된 415 회피).
        guard !rawVersion.hasSuffix(".zip") else {
            throw RegistryAbort(.notFound(detail: "소스 아카이브 다운로드는 아직 제공되지 않습니다.", instance: req.url.path))
        }
        try req.requireRegistryRepresentation(.json)

        // 버전 해석: 원본 그대로 우선 조회하고(실제 버전이 `.json`으로 끝나는 1.0.0-alpha.json 보존),
        // invalid/notFound이고 `.json`으로 끝나면 표현 확장자로 보고 떼어 재시도한다
        // (2.0.0-rc.1.json → 2.0.0-rc.1, 1.0.0.json → 1.0.0).
        let detail: ReleaseDetail
        do {
            detail = try await req.packageQuery.release(scope: scope, name: name, version: rawVersion)
        } catch let error as RegistryReadError {
            guard rawVersion.hasSuffix(".json"), error == .invalidVersion || error == .versionNotFound else {
                throw RegistryAbort(error, instance: req.url.path)
            }
            do {
                detail = try await req.packageQuery.release(scope: scope, name: name, version: String(rawVersion.dropLast(".json".count)))
            } catch let retryError as RegistryReadError {
                throw RegistryAbort(retryError, instance: req.url.path)
            }
        }

        // yanked 릴리스는 본문을 반환하지 않는다 → 410(DAL은 isYanked만 전달, 매핑은 라우트).
        guard !detail.isYanked else {
            throw RegistryAbort(.releaseGone, instance: req.url.path)
        }

        let base = try req.registryBaseURL()
        let scopeValue = detail.id.scope.value
        let nameValue = detail.id.name.value
        let versionString = detail.version.precedenceDescription

        let body = ReleaseMetadataBody(
            id: detail.id.value,
            version: versionString,
            resources: detail.resources.map(ReleaseResourceBody.init),
            metadata: EmptyObject(),
            // SE-0292 §4.2 publishedAt(ISO 8601). 레지스트리가 기록한 발행 시각(Release.created_at). 없으면 생략.
            publishedAt: detail.publishedAt.map(RegistryResponseFactory.iso8601String)
        )
        let response = try RegistryResponseFactory.json(body)

        // 주의: `Digest` 헤더는 표현(이 응답 본문)의 다이제스트이므로 소스 아카이브 체크섬을 여기 달지
        // 않는다(범용 검증기가 JSON 본문과 대조해 실패). 아카이브 Digest는 §4.4 zip 다운로드 응답에
        // 달리며(PR5), 아카이브 체크섬은 본문 `resources[].checksum`으로 전달된다.

        // Link: latest-version + (있으면) successor/predecessor. 모두 절대 URL.
        var links = LinkHeaderBuilder()
        if let latest = detail.latestVersion {
            links.add(
                url: RegistryURLBuilder.releaseURL(base: base, scope: scopeValue, name: nameValue, version: latest.precedenceDescription),
                rel: "latest-version"
            )
        }
        let neighbors = ReleaseNeighbors.around(detail.version, in: detail.siblings)
        if let successor = neighbors.successor {
            links.add(
                url: RegistryURLBuilder.releaseURL(base: base, scope: scopeValue, name: nameValue, version: successor.precedenceDescription),
                rel: "successor-version"
            )
        }
        if let predecessor = neighbors.predecessor {
            links.add(
                url: RegistryURLBuilder.releaseURL(base: base, scope: scopeValue, name: nameValue, version: predecessor.precedenceDescription),
                rel: "predecessor-version"
            )
        }
        if let value = links.headerValue {
            response.headers.replaceOrAdd(name: .link, value: value)
        }

        // 릴리스는 언제든 yank되어 410이 될 수 있고(이웃 Link도 변함), 본문 immutable과 무관하게
        // 응답 전체는 mutable이다 → 짧은 TTL로 stale 200/checksum이 yank를 우회하는 창을 제한한다.
        response.headers.replaceOrAdd(name: .cacheControl, value: "public, max-age=60")
        return response
    }
}

/// `successor-version`/`predecessor-version` 이웃 선정. `siblings`(precedence 내림차순, yanked
/// 포함·플래그됨)에서 요청 버전 기준 **non-yanked** 최근접 상/하위를 고른다(yanked로 유도 금지).
enum ReleaseNeighbors {
    static func around(
        _ version: SemanticVersion,
        in siblings: [ReleaseListItem]
    ) -> (successor: SemanticVersion?, predecessor: SemanticVersion?) {
        // siblings는 내림차순. successor = 더 높은 precedence 중 가장 가까운(=가장 낮은) non-yanked,
        // predecessor = 더 낮은 precedence 중 가장 가까운(=가장 높은) non-yanked.
        var successor: SemanticVersion?
        var predecessor: SemanticVersion?
        for item in siblings where !item.isYanked {
            if item.version > version {
                // 내림차순 순회: 더 높은 버전은 successor 후보이며, 마지막(=가장 낮은 > version)이 최근접.
                successor = item.version
            } else if item.version < version, predecessor == nil {
                // 내림차순 순회에서 처음 만나는 더 낮은 버전이 최근접 predecessor.
                predecessor = item.version
            }
        }
        return (successor, predecessor)
    }
}
