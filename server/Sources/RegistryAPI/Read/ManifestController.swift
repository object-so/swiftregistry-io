import Vapor
import RegistryCore

/// SE-0292 §4.3 매니페스트 라우트: `GET /{scope}/{name}/{version}/Package.swift[?swift-version=X]`.
///
/// - swift-version 미지정 → 무버전 기본 `Package.swift`를 `text/x-swift`로 반환.
/// - swift-version 지정 → **정확히** `Package@swift-{swift-version}.swift` 파일명과 일치하는 버전별
///   매니페스트가 있으면 그 내용을, 없으면 무버전 `Package.swift`로 **303 See Other** 리다이렉트(best-match
///   아님 — 파일명 정확 매칭). 200 응답에는 가용 버전별 매니페스트를 `Link rel="alternate"`로 노출한다.
/// - yanked 릴리스는 410 Gone(해석 제외 — 매니페스트도 제공하지 않음).
///
/// 조회기(`any PackageQuery`)·base URL은 PR3과 동일하게 `Request` 편의 프로퍼티로 주입된다.
struct ManifestController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.get(":scope", ":name", ":version", "Package.swift", use: manifest)
    }

    func manifest(_ req: Request) async throws -> Response {
        try req.requireRegistryRepresentation(.swift)
        let scope = try req.parameters.require("scope")
        let name = try req.parameters.require("name")
        let version = try req.parameters.require("version")

        let set: ManifestSet
        do {
            set = try await req.packageQuery.manifests(scope: scope, name: name, version: version, authorization: req.readAuthorization)
        } catch let error as RegistryReadError {
            // SwiftPM은 resolve 시 매니페스트도 fetch하므로, 은닉 private의 거부 read도 감사한다(Codex #216 F2).
            try await req.auditDeniedReadIfHidden(error: error, scope: scope, name: name, version: version)
            throw RegistryAbort(error, instance: req.url.path)
        }

        // yanked 릴리스는 해석에서 제외 → 매니페스트도 410(메타데이터와 동일 규약, 매핑은 라우트).
        guard !set.isYanked else {
            throw RegistryAbort(.releaseGone, instance: req.url.path)
        }

        let base = try req.registryBaseURL()

        // ?swift-version 파라미터의 **존재**를 협상 요청으로 본다(빈 값·값 없는 bare 키 포함). 존재하면
        // 정확히 `Package@swift-X.swift` 파일명 매칭, 없으면 303 → 기본(no-match도 303). 미지정만 기본 200.
        var components = URLComponents()
        components.query = req.url.query
        if let item = components.queryItems?.first(where: { $0.name == "swift-version" }) {
            let requested = item.value ?? ""
            let targetFilename = "Package@swift-\(requested).swift"
            if let alternate = set.alternates.first(where: { $0.filename == targetFilename }) {
                return manifestResponse(alternate.content, set: set, base: base)
            }
            // 정확 매칭 실패 → 무버전 Package.swift로 303(쿼리 없는 URL).
            let response = Response(status: .seeOther)
            response.headers.replaceOrAdd(
                name: .location,
                value: RegistryURLBuilder.manifestURL(base: base, scope: set.scope, name: set.name, version: set.version.precedenceDescription)
            )
            return response
        }

        // swift-version 미지정 → 무버전 기본 매니페스트.
        return manifestResponse(set.defaultManifest, set: set, base: base)
    }

    /// 200 매니페스트 응답을 구성하고 가용 버전별 매니페스트를 `Link rel="alternate"`로 단다.
    private func manifestResponse(_ content: ManifestContent, set: ManifestSet, base: String) -> Response {
        let response = RegistryResponseFactory.manifest(text: content.text, filename: content.filename)

        // 각 alternate를 Link로: <URL?swift-version=token>; rel="alternate"; filename="..."; swift-tools-version="..."
        var members: [String] = []
        for alternate in set.alternates {
            let token = filenameToken(alternate.filename)
            let url = RegistryURLBuilder.manifestURL(
                base: base, scope: set.scope, name: set.name,
                version: set.version.precedenceDescription, swiftVersion: token
            )
            members.append("<\(url)>; rel=\"alternate\"; filename=\"\(alternate.filename)\"; swift-tools-version=\"\(alternate.swiftToolsVersion)\"")
        }
        if !members.isEmpty {
            response.headers.replaceOrAdd(name: .link, value: members.joined(separator: ", "))
        }

        // 본문은 (release, filename)로 content-addressed지만 릴리스는 언제든 yank되어 410이 될 수 있고
        // (alternate Link도 변함) 응답 전체는 mutable이다 → immutable 금지, 짧은 TTL로 stale 200이 yank를
        // 우회하는 창을 제한한다(메타데이터 라우트와 동일 규약).
        response.headers.replaceOrAdd(name: .cacheControl, value: "public, max-age=60")
        return response
    }

    /// `Package@swift-<token>.swift`에서 `<token>`을 추출한다(파일명은 저장 시 형식이 보장됨).
    private func filenameToken(_ filename: String) -> String {
        String(filename.dropFirst("Package@swift-".count).dropLast(".swift".count))
    }
}
