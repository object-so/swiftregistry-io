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
    /// 달고, 저장소와 latest-version Link를 emit한다(목록은 MUTABLE → 짧은 revalidation 캐시).
    func listReleases(_ req: Request) async throws -> Response {
        try req.requireRegistryRepresentation(.json)
        let scope = try req.parameters.require("scope")
        // SE-0292: 클라이언트는 JSON 엔드포인트 경로에 `.json` 표현 확장자를 붙일 수 있다(name에 `.`은
        // 문법상 없으므로 명확히 확장자다). 검증 전에 제거.
        let name = Self.strippingJSONExtension(try req.parameters.require("name"))

        let result: ReleaseListResult
        do {
            result = try await req.packageQuery.listReleases(scope: scope, name: name, authorization: req.readAuthorization)
        } catch let error as RegistryReadError {
            try await req.auditDeniedReadIfHidden(error: error, scope: scope, name: name, version: nil)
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

        let response = try RegistryResponseFactory.releaseList(entries, id: "\(result.scope).\(result.name)")

        // §4.1 저장소 Link와 latest-version을 단일 헤더에 결합한다.
        var links = LinkHeaderBuilder()
        links.addRepositories(canonicalURL: result.canonicalRepositoryURL, repositoryURLs: result.repositoryURLs)
        if let latest = result.latestVersion {
            links.add(
                url: RegistryURLBuilder.releaseURL(base: base, scope: result.scope, name: result.name, version: latest.precedenceDescription),
                rel: "latest-version"
            )
        }
        if let value = links.headerValue {
            response.headers.replaceOrAdd(name: .link, value: value)
        }

        // 목록은 발행·게시 중단·격리 상태를 재검증해야 한다.
        response.headers.replaceOrAdd(name: .cacheControl, value: ReadCachePolicy.publicPackage)
        return response
    }

    // MARK: - §4.2 GET /{scope}/{name}/{version}

    /// 한 릴리스의 메타데이터를 렌더한다. yanked면 410 Gone(본문 없음). 비-yanked면 immutable 캐시,
    /// 소스 아카이브 digest가 있으면 `Digest: sha-256=<base64>`, 그리고 latest/successor/predecessor Link.
    func releaseMetadata(_ req: Request) async throws -> Response {
        let scope = try req.parameters.require("scope")
        let name = try req.parameters.require("name")
        let rawVersion = try req.parameters.require("version")

        // `.zip` 표현은 소스 아카이브 다운로드(§4.4) — `:version` 세그먼트 안에 `.zip`이 들어가므로 별도
        // 라우트로 등록할 수 없다. 여기서 분기해 전용 핸들러에 위임한다(메타데이터는 `.zip`을 양도).
        if rawVersion.hasSuffix(".zip"), req.registryAccept.accepts(.zip) || (try? SemanticVersion(rawVersion)) == nil {
            return try await serveSourceArchive(req, scope: scope, name: name, version: String(rawVersion.dropLast(".zip".count)))
        }
        try req.requireRegistryRepresentation(.json)

        // 버전 해석: 원본 그대로 우선 조회하고(실제 버전이 `.json`으로 끝나는 1.0.0-alpha.json 보존),
        // invalid/notFound이고 `.json`으로 끝나면 표현 확장자로 보고 떼어 재시도한다
        // (2.0.0-rc.1.json → 2.0.0-rc.1, 1.0.0.json → 1.0.0).
        let detail: ReleaseDetail
        do {
            detail = try await req.packageQuery.release(scope: scope, name: name, version: rawVersion, authorization: req.readAuthorization)
        } catch let error as RegistryReadError {
            guard rawVersion.hasSuffix(".json"), error == .invalidVersion || error == .versionNotFound else {
                // packageNotFound(은닉된 private)은 여기서 확정 throw된다 — retry는 version 문제에만 해당.
                try await req.auditDeniedReadIfHidden(error: error, scope: scope, name: name, version: rawVersion)
                throw RegistryAbort(error, instance: req.url.path)
            }
            let stripped = String(rawVersion.dropLast(".json".count))
            do {
                detail = try await req.packageQuery.release(scope: scope, name: name, version: stripped, authorization: req.readAuthorization)
            } catch let retryError as RegistryReadError {
                // `1.0.0.json`은 첫 조회가 `.invalidVersion`(구문)일 수 있어 가시성 신호가 아니다 — stripped 재시도가
                // 은닉 private로 `.packageNotFound`가 될 수 있으므로 여기서도 감사한다(Codex #216 F3).
                try await req.auditDeniedReadIfHidden(error: retryError, scope: scope, name: name, version: stripped)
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

        let includeSupplyChain = req.query[String.self, at: "include"] == "supply-chain"
        var body = ReleaseMetadataBody(
            id: detail.id.value,
            version: versionString,
            resources: detail.resources.map(ReleaseResourceBody.init),
            metadata: detail.metadata,
            // SE-0292 §4.2 publishedAt(ISO 8601). 레지스트리가 기록한 발행 시각(Release.created_at). 없으면 생략.
            publishedAt: detail.publishedAt.map(RegistryResponseFactory.iso8601String)
        )
        if includeSupplyChain {
            do {
                body.supplyChain = try await req.packageQuery.releaseEvidence(scope: scopeValue, name: nameValue,
                    version: versionString, authorization: req.readAuthorization).map(ReleaseEvidenceBody.init)
            } catch let error as RegistryReadError {
                throw RegistryAbort(error, instance: req.url.path)
            }
        }
        let response = try RegistryResponseFactory.releaseMetadata(body)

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

        // 릴리스와 인접 버전 링크는 게시 중단·격리 상태를 재검증해야 한다.
        response.headers.replaceOrAdd(name: .cacheControl, value: includeSupplyChain ? "private, no-store" : ReadCachePolicy.publicPackage)
        return response
    }

    // MARK: - §4.4 GET /{scope}/{name}/{version}.zip (소스 아카이브 다운로드, proxy-stream)

    /// 객체 스토리지에서 소스 아카이브를 **버퍼링 없이** 프록시 스트리밍한다(presigned 리다이렉트 아님 —
    /// 무결성/yank/감사 seam을 레지스트리가 통제). `.zip` 경로 suffix 자체가 표현 선택자이므로 Accept
    /// 게이트(415)를 두지 않는다. 존재/yank/디스크립터를 먼저 해소: yanked → 410, 아티팩트 부재 → 404.
    /// GET의 단일 Range는 206을 반환하고 충족할 수 없는 Range는 416 문제 상세와 Content-Range를 반환한다.
    func serveSourceArchive(_ req: Request, scope: String, name: String, version: String) async throws -> Response {
        // 1) yank 단락: 스트리밍 전에 410(메타데이터/매니페스트와 동일 규약, release()의 isYanked).
        let detail: ReleaseDetail
        do {
            detail = try await req.packageQuery.release(scope: scope, name: name, version: version, authorization: req.readAuthorization)
        } catch let error as RegistryReadError {
            try await req.auditDeniedReadIfHidden(error: error, scope: scope, name: name, version: version)
            throw RegistryAbort(error, instance: req.url.path)       // .packageNotFound/.versionNotFound → 404
        }
        guard !detail.isYanked else {
            throw RegistryAbort(.releaseGone, instance: req.url.path)   // 410
        }

        // 2) 다운로드 디스크립터(storageKey/checksum/byteSize) — 와이어 비노출. 아티팩트 행 부재 → 404.
        let descriptor: SourceArchiveDescriptor
        do {
            descriptor = try await req.packageQuery.sourceArchive(scope: scope, name: name, version: version, authorization: req.readAuthorization)
        } catch let error as RegistryReadError {
            throw RegistryAbort(error, instance: req.url.path)       // .artifactNotFound → 404
        }

        // 3) 스토어 미구성(디스크립터는 있으나 스토리지 팩토리 없음) → 500(구성 오류, 내부 노출 없음).
        guard let store = req.artifactStore else {
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        // byteSize는 신뢰 대상이지만 음수는 Range 계산/count를 깨뜨리므로 방어적으로 단락(DB CHECK 백스톱).
        guard descriptor.byteSize >= 0 else {
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }

        let total = descriptor.byteSize
        // 파일명은 **검증된** 도메인 값에서만 만든다(raw 경로 세그먼트 인젝션 방지).
        let filename = Self.archiveFilename(scope: detail.id.scope.value, name: detail.id.name.value, version: detail.version.precedenceDescription)

        let rangeHeader = req.method == .GET ? req.headers.first(name: .range) : nil
        switch RegistryByteRange.parse(rangeHeader, total: total) {
        case .none:
            return try await streamArchive(req, store: store, descriptor: descriptor, range: nil, total: total, filename: filename, status: .ok)
        case .satisfiable(let range):
            return try await streamArchive(req, store: store, descriptor: descriptor, range: range, total: total, filename: filename, status: .partialContent)
        case .unsatisfiable:
            throw Abort(.rangeNotSatisfiable, headers: [
                "Content-Range": "bytes */\(total)",
                "Accept-Ranges": "bytes",
            ])
        }
    }

    /// `bodyless`는 직접 스트리밍하는 HEAD처럼 본문을 보내지 않는 응답에만 쓴다. 서명 URL은 HEAD여도 내려받기에 쓸 수 있으므로 센다.
    private func recordTransfer(_ req: Request, descriptor: SourceArchiveDescriptor, at: Date, bodyless: Bool = false) async throws {
        guard !bodyless else { return }
        guard let factory = req.application.transferLedgerFactory else {
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        do {
            let requester = req.readIdentity?.actor?.tokenID?.uuidString.lowercased() ?? "anonymous"
            try await factory(req).record(storageKey: descriptor.storageKey, requester: requester, at: at)
        } catch {
            req.logger.error("전송 원장 기록 실패")
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
    }

    private func bindTransferReference(
        _ req: Request, reference: DownloadTransferReference, storageKey: String
    ) async throws {
        do {
            try await req.application.downloadTransferReferenceFactory?(req).bind(reference, storageKey: storageKey)
        } catch {
            req.logger.error("Download transfer reference binding failed")
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
    }

    /// 스토리지 객체를 열어 Vapor **managed async** 스트리밍 응답으로 흘려보낸다(전체 200/부분 206 공통).
    /// managedAsyncStream은 프레임워크가 태스크/취소를 소유하므로 클라이언트 중단이 업스트림 반복으로
    /// 전파되어 누수 없이 끊긴다(`.end`/`.error`는 프레임워크가 처리 — 클로저에서 호출 금지).
    private func streamArchive(
        _ req: Request, store: any ArtifactStore, descriptor: SourceArchiveDescriptor,
        range: ByteRange?, total: Int64, filename: String, status: HTTPResponseStatus
    ) async throws -> Response {
        let requestedAt = Date()
        if req.application.environment == .production, descriptor.visibility == .private {
            let reference: UUID? = req.method == .GET && req.application.downloadTransferReferenceFactory != nil ? UUID() : nil
            let url: URL
            do {
                url = try await store.signedDownloadURL(storageKey: descriptor.storageKey, expectedByteCount: descriptor.byteSize,
                                                        expiresIn: 60, transferReference: reference)
            }
            catch ArtifactStoreError.objectNotFound {
                throw RegistryAbort(.artifactNotFound, instance: req.url.path)
            } catch {
                req.logger.error("private archive URL signing failed")
                throw RegistryAbort(.internalServerError(instance: req.url.path))
            }
            guard url.scheme == "https", let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil, url.fragment == nil else {
                throw RegistryAbort(.internalServerError(instance: req.url.path))
            }
            if let reference {
                try await bindTransferReference(req, reference: .init(id: reference, source: .signed, maximumBytes: total,
                                                                     issuedAt: requestedAt), storageKey: descriptor.storageKey)
            }
            try await recordTransfer(req, descriptor: descriptor, at: requestedAt)
            let response = Response(status: .seeOther)
            response.headers.replaceOrAdd(name: .location, value: url.absoluteString)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            if let signing = descriptor.signing {
                response.headers.replaceOrAdd(name: "X-Swift-Package-Signature-Format", value: signing.signatureFormat)
                response.headers.replaceOrAdd(name: "X-Swift-Package-Signature", value: signing.signatureBase64Encoded)
            }
            return response
        }
        let object: ArtifactObject
        do {
            object = try await store.open(storageKey: descriptor.storageKey, range: range)
        } catch ArtifactStoreError.objectNotFound {
            throw RegistryAbort(.artifactNotFound, instance: req.url.path)   // DB 행은 있으나 객체 부재 → 404
        } catch {
            req.logger.report(error: error)
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }

        let bodyCount = range?.length ?? total
        // managedAsyncStream(count:)은 정확히 count 바이트를 요구한다. 스토어가 알려준 실제 길이와
        // descriptor 기반 기대치가 어긋나면(재업로드·잘린 객체·S3 부분응답 불일치) Content-Length를
        // 이미 광고한 응답이 under-run되어 행/중단된다 → 스트리밍 전에 단락하고 500(내부 노출 없음).
        guard object.byteCount == bodyCount else {
            req.logger.error("source archive byte-count mismatch (store=\(object.byteCount) expected=\(bodyCount)) for \(descriptor.storageKey)")
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        let edgeIDs = req.headers["X-SwiftRegistry-Delivery-ID"]
        if req.method == .GET, req.application.downloadTransferReferenceFactory != nil, edgeIDs.count == 1,
           let reference = UUID(uuidString: edgeIDs[0]) {
            try await bindTransferReference(req, reference: .init(id: reference, source: .registry, maximumBytes: bodyCount,
                                                                 issuedAt: requestedAt), storageKey: descriptor.storageKey)
        }
        try await recordTransfer(req, descriptor: descriptor, at: requestedAt, bodyless: req.method == .HEAD)
        let response = Response(status: status)
        // Content-Version/Vary는 협상 미들웨어가 응답 경로에서 스탬프 → 여기서 금지.
        response.headers.replaceOrAdd(name: .contentType, value: RegistrySuffix.zip.responseMediaType)   // application/zip
        response.headers.replaceOrAdd(name: .contentDisposition, value: "attachment; filename=\"\(filename)\"")
        response.headers.replaceOrAdd(name: .acceptRanges, value: "bytes")
        // 아카이브의 SHA-256은 불변이며 접근 가능 여부는 재검증해야 한다.
        response.headers.replaceOrAdd(name: .eTag, value: "\"\(descriptor.checksum)\"")
        response.headers.replaceOrAdd(name: .cacheControl, value: ReadCachePolicy.publicPackage)
        if let signing = descriptor.signing {
            // 부분 응답에서도 서명은 전체 아카이브에 대한 분리 서명이다.
            response.headers.replaceOrAdd(name: "X-Swift-Package-Signature-Format", value: signing.signatureFormat)
            response.headers.replaceOrAdd(name: "X-Swift-Package-Signature", value: signing.signatureBase64Encoded)
        }

        if let range {
            // 206: Content-Range + 부분 길이. Digest는 전체 리소스 헤더라 부분 응답에선 생략.
            response.headers.replaceOrAdd(name: .contentRange, value: "bytes \(range.start)-\(range.end)/\(total)")
        } else if let base64 = descriptor.sha256Base64 {
            // 200 전체: Digest(전체 아카이브). 저장 hex → base64(재해시 없음) — resources[].checksum과 동일 바이트.
            response.headers.replaceOrAdd(name: "Digest", value: "sha-256=\(base64)")
        }

        // Content-Length는 count로 단일 설정(헤더 중복 금지). managedAsyncStream은 정확히 count 바이트를 요구.
        let stream = object.stream
        response.body = .init(managedAsyncStream: { writer in
            for try await buffer in stream {
                try await writer.write(.buffer(buffer))
            }
        }, count: Int(bodyCount))
        return response
    }

    /// SwiftPM 인식 가능한 ASCII 파일명: `{scope}.{name}@{version}.zip`. scope/name 문법(IdentifierRules)과
    /// SemVer precedence 정규형은 따옴표/제어문자가 없어 인용부호 인젝션이 없다(RFC 6266 ext-value 불요).
    static func archiveFilename(scope: String, name: String, version: String) -> String {
        "\(scope).\(name)@\(version).zip"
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
