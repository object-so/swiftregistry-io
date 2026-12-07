import Foundation
import Vapor
import RegistryCore

/// SE-0391 발행 엔드포인트: `PUT /{scope}/{name}/{version}` (multipart/form-data).
///
/// 흐름: ``AuthGuard``(write) → multipart `source-archive` 수신 → ``ArchiveValidator``(무압축해제 구조 검증,
/// 실 zlib inflate) → ``ManifestExtractor`` → SHA-256 → 객체 스토리지에 **콘텐츠 주소 키**로 immutable put →
/// ``PublishStore``로 영속(한 트랜잭션) → **201 Created + Location**. 모든 실패는 ``RegistryAbort``로 던져
/// ``ProblemErrorMiddleware``가 problem+json으로 렌더한다(413/422/409/401/403). 스토어 미구성은 fail-closed
/// 500(아티팩트를 put하기 전에 검사해 고아 객체를 만들지 않는다).
struct PublishController: RouteCollection {
    /// 아카이브 검증 한도(`PUBLISH_MAX_*` 환경변수로 구성, 미설정 시 기본값). HTTP 본문 수집 상한과 구조
    /// 검증(파일 수·비압축 크기·압축비)에 함께 쓰인다.
    let limits: ArchiveLimits
    let signingValidation: SigningValidation

    init(limits: ArchiveLimits = .resolved { Environment.get($0) }, signingValidation: SigningValidation = .init()) {
        self.limits = limits
        self.signingValidation = signingValidation
    }

    func boot(routes: any RoutesBuilder) throws {
        try PublishJobs.boot(routes: routes)
        // body 수집 상한을 limits.maxArchiveBytes(기본 200 MiB)와 정렬한다 — 초과 업로드는 핸들러 진입 전에
        // 413으로 끊긴다(스트리밍 조기 차단). 세밀한 구조 한도(파일 수·압축비 등)는 ArchiveValidator가 강제.
        // PublishAuditMiddleware는 AuthGuard **바깥**에 둬 인증 실패(401)까지 실패 감사 대상에 포함시킨다.
        routes.grouped(PublishAuditMiddleware())
            .grouped(AuthGuard(require: .packagePublish, allowBasic: true, allowTrustedPublishing: true))
            .on(.PUT, ":scope", ":name", ":version",
                // 본문 상한 = 아카이브 상한 + 멀티파트의 나머지(서명 두 개·메타데이터·경계·헤더)의 여유. 여유가 없으면 상한에
                // 가까운 아카이브는 미서명으로만 publish 할 수 있다. 아카이브 자체의 상한은 디코드한 뒤 ArchiveValidator 가 본다.
                body: .collect(maxSize: ByteCount(integerLiteral: Self.collectedBodyLimit(maxArchiveBytes: limits.maxArchiveBytes))), use: publish)
    }

    /// 레지스트리 CA는 여러 조직에 발급한다. 그 체인의 서명자는 게시 조직에 등록·승인(active)된 인증서여야 한다.
    static func registrySignerAllowed(_ signer: SigningCertificate, registryCA: RegistryCA?, trustRoots: [TrustRoot],
                                      signature: [UInt8], data: [UInt8], validationTime: Date,
                                      keyStatuses: [String: SigningCertificateStatus]) async throws -> Bool {
        // Configured CA certificates plus roots stored by approveCA, so removing the CA config cannot fail open.
        let configured = try (registryCA.map { [$0.certificate] + $0.previousCertificates } ?? []).map {
            try TrustRoot(name: "Registry CA", certificate: $0)
        }
        let roots = configured + trustRoots.filter { $0.name.hasPrefix("Registry CA ") }
        guard !roots.isEmpty else { return true }
        // Validate the CMS chain (including embedded intermediates) against configured certificates only.
        let registryChain = try await PackageSignatureVerifier().verify(format: "cms-1.0.0", signatureBytes: signature,
            dataBytes: data, trustRoots: roots, statusOf: { _ in .active }, validationTime: validationTime, expiryWarningInterval: 0)
        guard registryChain.isAccepted else { return true }
        return keyStatuses[signer.publicKeyFingerprint] == .active
    }

    func publish(_ req: Request) async throws -> Response {
        let path = req.url.path
        let coordinates = try Self.coordinates(req)

        // 응답 Location의 base URL을 **부수효과(put/영속) 이전에** 해소한다 — 운영에서 REGISTRY_BASE_URL이
        // 미설정이면 `registryBaseURL()`이 fail-closed로 throw한다. 이를 put·영속 뒤에 두면, 발행은 완료됐는데
        // 500을 돌려 재시도가 409(이미 발행됨)를 보는 모순이 생긴다. 먼저 해소해 그 전에 실패시킨다.
        let base = try req.registryBaseURL()

        // AuthGuard 통과 후에만 도달 — 신원은 보장된다(없으면 구성 오류 → fail-closed 500).
        guard let identity = req.publishIdentity else {
            req.logger.error("AuthGuard 통과 후 publishIdentity가 없습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        // 스토어를 **부수효과(put) 이전에** 해소한다 — 미구성이면 fail-closed 500(고아 객체 방지).
        guard let artifactStore = req.artifactStore else {
            req.logger.error("아티팩트 스토어가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }
        guard let publishStore = req.publishStore else {
            req.logger.error("발행 스토어가 구성되지 않았습니다.")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        let parts = try Self.multipartParts(req)
        let archiveBytes = try Self.partBytes(parts, name: "source-archive", path: path, required: true)!
        let metadataBytes = try Self.partBytes(parts, name: "metadata", path: path, limit: ReleaseMetadata.maxBytes)
        let metadata: ReleaseMetadata?
        do { metadata = try metadataBytes.map { try ReleaseMetadata.validate($0) } }
        catch let error as ReleaseMetadata.ValidationError {
            throw RegistryAbort(.unprocessableEntity(detail: error.detail, instance: path))
        }
        let signature = try await verifySignature(req, parts: parts, archive: archiveBytes, metadata: metadataBytes, coordinates: coordinates,
                                                  identity: identity, store: publishStore)

        // 서명 검증 직후 인가·중복·정책을 사전 점검한다. 아티팩트 put 전에 대부분의 거부를 끝낸다.
        do {
            _ = try await publishStore.checkSigningPolicy(coordinates, identity: identity, signer: signature?.signer)
        } catch let error as PublishStoreError {
            Self.recordPolicyRejection(req, error: error, signer: signature?.signer)
            throw RegistryAbort(Self.problem(for: error, instance: path))
        }

        guard archiveBytes.count <= limits.maxArchiveBytes else {
            throw RegistryAbort(PublishErrorMapper.problem(for: ArchiveValidationError.archiveTooLarge(archiveBytes.count), instance: path))
        }
        let visibility = Self.visibility(req.headers.first(name: "X-Swift-Registry-Visibility"))
        if req.headers["Prefer"].flatMap({ $0.split(separator: ",") }).contains(where: {
            $0.trimmingCharacters(in: .whitespaces).lowercased() == "respond-async"
        }) {
            return try await PublishJobs.enqueue(req, coordinates: coordinates, identity: identity,
                archive: archiveBytes, metadata: metadata, signature: signature, visibility: visibility, base: base)
        }
        try await Self.complete(coordinates: coordinates, identity: identity, archiveBytes: archiveBytes,
            metadata: metadata, signature: signature, visibility: visibility, limits: limits,
            publishStore: publishStore, artifactStore: artifactStore, path: path, logger: req.logger,
            onStoreError: { Self.recordPolicyRejection(req, error: $0, signer: signature?.signer) })

        // 201 Created + Location(절대 릴리스 URL — base는 위에서 부수효과 전에 미리 해소).
        let location = RegistryURLBuilder.releaseURL(
            base: base,
            scope: coordinates.scope.value,
            name: coordinates.name.value,
            version: coordinates.version.precedenceDescription
        )
        let response = Response(status: .created)
        response.headers.replaceOrAdd(name: .location, value: location)
        return response
    }

    /// Single archive validation/extraction/persistence pipeline for synchronous and queued publication.
    static func complete(coordinates: PublishCoordinates, identity: PublishIdentity, archiveBytes: [UInt8],
                         metadata: ReleaseMetadata?, signature: PublishSignature?, visibility: PackageVisibility,
                         limits: ArchiveLimits, publishStore: any PublishStore, artifactStore: any ArtifactStore,
                         path: String, logger: Logger, onStoreError: (PublishStoreError) -> Void = { _ in }) async throws {
        // 구조 검증(무압축해제) + 매니페스트 추출 — deflate는 실 zlib으로 inflate-verify한다.
        let validated: ValidatedArchive
        do {
            validated = try ArchiveValidator.validate(archiveBytes, limits: limits, inflate: ZlibInflate.zipInflate)
        } catch let error as ArchiveValidationError {
            throw RegistryAbort(PublishErrorMapper.problem(for: error, instance: path))
        }
        let manifests: ExtractedPackage
        do {
            manifests = try ManifestExtractor.extract(from: validated, bytes: archiveBytes, inflate: ZlibInflate.zipInflate)
        } catch let error as ManifestExtractionError {
            throw RegistryAbort(PublishErrorMapper.problem(for: error, instance: path))
        }

        let checksum = SourceArchiveChecksum.sha256Hex(archiveBytes)
        let storageKey = Self.storageKey(coordinates, checksum: checksum)

        // 스토어가 durable claim을 획득한 뒤 PUT을 실행하고, 영속 트랜잭션에서 claim을 재검사한다.
        do {
            _ = try await publishStore.publish(PublishInput(
                coordinates: coordinates,
                identity: identity,
                checksum: checksum,
                byteSize: archiveBytes.count,
                storageKey: storageKey,
                manifests: manifests,
                // 레거시 요청/큐 호환 필드. 실제 공개 범위는 선행 생성한 패키지의 저장값을 따른다.
                visibility: visibility,
                signature: signature, metadata: metadata
            ), storingArchive: {
                try await artifactStore.put(storageKey: storageKey, bytes: archiveBytes, contentType: "application/zip")
            })
        } catch let error as PublishStoreError {
            onStoreError(error)
            throw RegistryAbort(Self.problem(for: error, instance: path))
        } catch let error as RegistryAbort {
            throw error
        } catch ArtifactStoreError.storageUnavailable {
            throw TemporaryPublishFailure(problem: .internalServerError(instance: path))
        } catch {
            // 업로드·영속의 예기치 못한 오류는 내부 정보 노출 없이 일관된 500으로 매핑한다
            // (계약상 모든 발행 실패는 problem+json). 원 오류는 진단용으로만 로깅한다.
            logger.error("발행 저장 실패 (\(coordinates.scope.value)/\(coordinates.name.value)@\(coordinates.version.precedenceDescription)): \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }

    }

    private func verifySignature(_ req: Request, parts: [(headers: [(String, String)], body: ByteBuffer)], archive: [UInt8], metadata: [UInt8]?,
                                 coordinates: PublishCoordinates, identity: PublishIdentity, store: any PublishStore) async throws -> PublishSignature? {
        let path = req.url.path
        let formats = req.headers["X-Swift-Package-Signature-Format"]
        let archiveSignature = try Self.partBytes(parts, name: "source-archive-signature", path: path, limit: Self.maxSignatureBytes)
        let metadataSignature = try Self.partBytes(parts, name: "metadata-signature", path: path, limit: Self.maxSignatureBytes)
        return try await Self.verifySignature(formats: formats, archiveSignature: archiveSignature,
            metadataSignature: metadataSignature, archive: archive, metadata: metadata, coordinates: coordinates,
            identity: identity, store: store, path: path, signingValidation: signingValidation,
            registryCAProvider: req.application.registryCAProvider,
            audit: { req.storage[PublishSignatureAuditKey.self] = $0 })
    }

    /// HTTP and workers verify the original bytes against current organization signing material.
    static func verifySignature(formats: [String], archiveSignature: [UInt8]?, metadataSignature: [UInt8]?,
                                archive: [UInt8], metadata: [UInt8]?, coordinates: PublishCoordinates,
                                identity: PublishIdentity, store: any PublishStore, path: String,
                                signingValidation: SigningValidation = .init(),
                                registryCAProvider: @Sendable () throws -> RegistryCA,
                                audit: (String) -> Void = { _ in }) async throws -> PublishSignature? {
        guard !formats.isEmpty || archiveSignature != nil || metadataSignature != nil else { return nil }
        audit("signature=invalid")
        guard formats.count == 1, formats[0] == "cms-1.0.0", let archiveSignature, !archiveSignature.isEmpty else {
            throw RegistryAbort(.unprocessableEntity(detail: "서명 형식 헤더와 소스 아카이브 서명이 함께 필요합니다(cms-1.0.0).", instance: path))
        }
        guard metadata == nil || metadataSignature != nil else {
            throw RegistryAbort(.unprocessableEntity(detail: "서명된 소스 아카이브에 metadata를 포함하면 metadata-signature가 필요합니다.", instance: path))
        }
        let material: PublishSigningMaterial
        do { material = try await store.signingMaterial(coordinates, identity: identity) }
        catch let error as PublishStoreError { throw RegistryAbort(Self.problem(for: error, instance: path)) }
        let time = signingValidation.now()
        let registryCA: RegistryCA?
        do { registryCA = try registryCAProvider() }
        catch RegistryCA.Failure.unavailable { registryCA = nil }
        catch { throw RegistryAbort(.serviceUnavailable(instance: path)) }
        func verify(_ bytes: [UInt8], data: [UInt8]) async throws -> SigningCertificate {
            let result = try await PackageSignatureVerifier().verify(format: formats[0], signatureBytes: bytes, dataBytes: data,
                trustRoots: material.trustRoots, statusOf: { material.keyStatuses[$0] ?? .active },
                validationTime: time, expiryWarningInterval: signingValidation.expiryWarningInterval)
            audit("signature=\(result.decision.rawValue)" + (result.signer.map { ";signer=\($0.fingerprint)" } ?? ""))
            guard result.isAccepted, let signer = result.signer else {
                throw RegistryAbort(.unprocessableEntity(detail: result.diagnostic.title, instance: path))
            }
            guard try await Self.registrySignerAllowed(signer, registryCA: registryCA, trustRoots: material.trustRoots,
                signature: bytes, data: data, validationTime: time, keyStatuses: material.keyStatuses) else {
                throw RegistryAbort(.unprocessableEntity(detail: "이 조직에 등록된 서명 인증서가 아닙니다", instance: path))
            }
            return signer
        }
        let signer = try await verify(archiveSignature, data: archive)
        if let metadataSignature {
            guard !metadataSignature.isEmpty, let metadata else {
                throw RegistryAbort(.unprocessableEntity(detail: "메타데이터 서명에는 메타데이터 파트가 필요합니다.", instance: path))
            }
            // 두 서명은 **같은 인증서**의 것이어야 한다. 저장하는 서명자 정보(지문·subject)는 하나이므로, 같은 키로 다시
            // 발급받은 다른 인증서의 메타데이터 서명을 받아도 그 서명이 아카이브 쪽 인증서의 것으로 기록된다.
            guard try await verify(metadataSignature, data: metadata).fingerprint == signer.fingerprint else {
                audit("signature=signerMismatch;signer=\(signer.fingerprint)")
                throw RegistryAbort(.unprocessableEntity(detail: "소스 아카이브 서명과 메타데이터 서명의 서명자가 다릅니다.", instance: path))
            }
        }
        return PublishSignature(format: formats[0], archive: Data(archiveSignature), metadata: metadataSignature.map { Data($0) }, signer: signer,
                                verifiedAgainstRoots: Set(material.trustRoots.map(\.fingerprint)))
    }

    private static func recordPolicyRejection(_ req: Request, error: PublishStoreError, signer: SigningCertificate?) {
        if case let .signingPolicyRejected(reason) = error {
            req.storage[PublishSigningPolicyAuditKey.self] = .init(reason: reason, signerFingerprint: signer?.fingerprint)
        }
    }

    // MARK: - Helpers

    /// `X-Swift-Registry-Visibility` 헤더 → ``PackageVisibility``. 미지정/공백/미지의 값은 **`.private`**(fail-safe)로
    /// 매핑한다 — 신규 패키지는 보수적으로 비공개로 만들고, 공개는 발행자가 `public`을 명시할 때만 한다.
    static func visibility(_ raw: String?) -> PackageVisibility {
        guard let value = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else {
            return .private
        }
        return PackageVisibility(rawValue: value) ?? .private
    }

    /// 경로 `{scope}/{name}/{version}`를 검증된 값 타입으로 파싱한다(형식 위반 → 400).
    static func coordinates(_ req: Request) throws -> PublishCoordinates {
        let rawScope = try req.parameters.require("scope")
        let rawName = try req.parameters.require("name")
        let rawVersion = try req.parameters.require("version")
        let scope: Scope, name: PackageName, version: SemanticVersion
        do {
            scope = try Scope(rawScope)
            name = try PackageName(rawName)
            version = try SemanticVersion(rawVersion)
        } catch let error as ScopeError {
            throw RegistryAbort(.badRequest(detail: error.description, instance: req.url.path))
        } catch let error as PackageNameError {
            throw RegistryAbort(.badRequest(detail: error.description, instance: req.url.path))
        } catch let error as SemanticVersionError {
            throw RegistryAbort(.badRequest(detail: error.description, instance: req.url.path))
        }
        // 버전 문자열의 길이 상한. SemVer 문법에는 길이 제한이 없지만, 버전은 다운로드 응답의 `Content-Disposition`
        // 파일 이름에 그대로 들어간다 — 서명 헤더와 합쳐 HTTP/2 헤더 목록 한도를 넘는 릴리스를 받지 않는다
        // (``maxSignatureBytes`` 의 예산). scope·이름에는 이미 상한이 있다(39·100).
        guard rawVersion.utf8.count <= Self.maxVersionLength else {
            throw RegistryAbort(.badRequest(detail: "버전 문자열이 너무 깁니다(최대 \(Self.maxVersionLength)바이트).", instance: req.url.path))
        }
        // 🔴 **예약 스코프는 여기서 막는다 — 오브젝트 스토어 쓰기보다 앞이다.**
        // 라우터는 대소문자를 구분하므로 `PUT /API/pkg/1.0.0` 은 정적 `/api` 분기를 타지 않고
        // `:scope` 로 들어온다. 그대로 두면 정규화된 `api` 로 **201 을 주면서 Location 은 404 로
        // 라우팅되는** 패키지와 아티팩트가 남는다(#322 리뷰 지적). 조직 생성 경로만 막아서는
        // 부족하고, **스코프를 만드는 모든 경로**에서 막아야 한다.
        guard !ReservedScope.isReserved(scope) else {
            var problem = RegistryProblem.badRequest(
                detail: "예약된 scope입니다: '\(scope.value)' 는 레지스트리 루트 경로와 겹쳐 조회가 라우팅되지 않습니다.",
                instance: req.url.path
            )
            problem.type = ReservedScope.problemType
            throw RegistryAbort(problem)
        }

        // 경로 버전은 **precedence 정규형**이어야 한다. build 메타데이터(예: `1.0.0+ios`)는 precedence에서
        // 무시되어 `1.0.0`으로 저장·Location되므로(요청 경로와 불일치 → 모호) 거부한다. Release도 정규형만
        // 저장하므로(유니크/해석 일관성) 이 거부가 경로↔저장 동치를 보장한다.
        guard version.precedenceDescription == rawVersion else {
            throw RegistryAbort(.badRequest(
                detail: "버전은 SemVer precedence 정규형이어야 합니다(build 메타데이터 불가): '\(rawVersion)'.",
                instance: req.url.path
            ))
        }
        return PublishCoordinates(scope: scope, name: name, version: version)
    }

    /// multipart/form-data 본문에서 `source-archive` 파트의 **원시 아카이브 바이트**를 추출한다. Vapor `File`
    /// 디코딩과 달리 **filename 메타데이터를 요구하지 않으며**(SE-0391 예시는 filename을 생략한다),
    /// `Content-Transfer-Encoding: base64`(SE-0391 예시가 사용)면 디코드한다. 비-multipart → 415,
    /// `source-archive` 파트 부재 → 422, 지원하지 않는 CTE → 422.
    private static func multipartParts(_ req: Request) throws -> [(headers: [(String, String)], body: ByteBuffer)] {
        let path = req.url.path
        guard let contentType = req.headers.contentType,
              contentType.type == "multipart", contentType.subType == "form-data",
              let boundary = contentType.parameters["boundary"], !boundary.isEmpty else {
            throw RegistryAbort(.unsupportedMediaType(
                detail: "Content-Type은 'multipart/form-data; boundary=...'여야 합니다.", instance: path))
        }
        guard let body = req.body.data else {
            throw RegistryAbort(.unprocessableEntity(detail: "요청 본문이 비어 있습니다.", instance: path))
        }

        // multipart-kit 스트리밍 파서로 파트(헤더+본문)를 수집한다(동기). Vapor가 MultipartKit를 재노출한다.
        let accumulator = MultipartAccumulator()
        let parser = MultipartParser(boundary: boundary)
        parser.onHeader = { name, value in accumulator.headers.append((name, value)) }
        parser.onBody = { buffer in accumulator.body.writeBuffer(&buffer) }
        parser.onPartComplete = { accumulator.completePart() }
        do {
            try parser.execute(body)
        } catch {
            throw RegistryAbort(.unprocessableEntity(detail: "multipart 본문을 파싱할 수 없습니다.", instance: path))
        }

        return accumulator.parts
    }

    static func sourceArchiveBytes(_ req: Request) throws -> [UInt8] {
        try partBytes(multipartParts(req), name: "source-archive", path: req.url.path, required: true)!
    }

    private static func partBytes(_ parts: [(headers: [(String, String)], body: ByteBuffer)], name: String,
                                  path: String, required: Bool = false, limit: Int? = nil) throws -> [UInt8]? {
        let matches = parts.filter { partName($0.headers) == name }
        guard name == "source-archive" || matches.count <= 1 else { throw RegistryAbort(.unprocessableEntity(detail: "multipart 파트가 중복되었습니다.", instance: path)) }
        guard let part = matches.first else {
            if required { throw RegistryAbort(.unprocessableEntity(detail: "multipart/form-data 본문에 '\(name)' 파트가 필요합니다.", instance: path)) }
            return nil
        }
        // 인코딩된 크기의 사전 검사. 가장 크게 불어나는 인코딩은 quoted-printable(바이트마다 `=XX` 3배 + 76자마다
        // 소프트 줄바꿈)이므로 4배까지 받는다. 디코드한 크기의 상한은 아래에서 따로 본다.
        if let limit, part.body.readableBytes > limit * 4 {
            throw RegistryAbort(.payloadTooLarge(detail: "\(name) 파트의 크기 상한을 초과했습니다.", instance: path))
        }
        let bytes = try decodePart(part, name: name, path: path)
        if let limit, bytes.count > limit {
            throw RegistryAbort(.payloadTooLarge(detail: "\(name) 파트의 크기 상한을 초과했습니다.", instance: path))
        }
        return bytes
    }

    private static func decodePart(_ part: (headers: [(String, String)], body: ByteBuffer), name: String, path: String) throws -> [UInt8] {
        let raw = Array(part.body.readableBytesView)

        // Content-Transfer-Encoding 처리. 미지정/binary/7bit/8bit는 원시, base64 는 디코드. quoted-printable 은 **아카이브가
        // 아닌 파트**(메타데이터·서명 — 레지스트리 명세의 서명된 publish 예시가 메타데이터에 쓴다)에서만 디코드한다:
        // 아카이브는 계약대로 422 다(3배로 불어난 본문을 받을 상한 여유도 두지 않는다). 그 외는 명시적으로 거부한다
        // (잘못 해석한 바이트를 저장·서빙하지 않도록).
        switch Self.headerValue(part.headers, "content-transfer-encoding")?.lowercased() {
        case nil, "", "binary", "7bit", "8bit":
            return raw
        case "base64":
            guard let ascii = String(bytes: raw, encoding: .ascii),
                  let decoded = Data(base64Encoded: ascii, options: .ignoreUnknownCharacters) else {
                throw RegistryAbort(.unprocessableEntity(
                    detail: "\(name)의 base64 인코딩이 유효하지 않습니다.", instance: path))
            }
            return Array(decoded)
        case "quoted-printable" where name != "source-archive":
            guard let decoded = Self.decodeQuotedPrintable(raw) else {
                throw RegistryAbort(.unprocessableEntity(
                    detail: "\(name)의 quoted-printable 인코딩이 유효하지 않습니다.", instance: path))
            }
            return decoded
        case .some(let encoding):
            throw RegistryAbort(.unprocessableEntity(
                detail: "지원하지 않는 Content-Transfer-Encoding: '\(encoding)'.", instance: path))
        }
    }

    /// 서명 하나의 상한(디코드한 CMS 바이트). 다운로드 응답은 서명을 base64 로 **헤더 하나**에 싣는다
    /// (`X-Swift-Package-Signature`). 가장 좁은 한도는 HTTP/2 의 헤더 목록 전체 크기다 — SwiftNIO HTTP/2 의 기본값이
    /// 16 KiB 다. 8 KiB 는 base64 로 약 10.9 KiB 라, 나머지 응답 헤더를 더해도 그 안에 든다(HTTP/1 의 헤더 필드
    /// 상한 80 KiB 는 훨씬 넓다). P-256 서명과 인증서 몇 장의 CMS 는 보통 수 KiB 다.
    static let maxSignatureBytes = 8192
    /// 발행할 수 있는 버전 문자열의 상한(바이트). 위 예산의 «나머지 헤더»가 유한하도록 파일 이름의 길이를 묶는다.
    static let maxVersionLength = 256
    /// 멀티파트 본문에서 아카이브를 뺀 나머지의 여유: 서명 두 개(가장 크게 불어나는 quoted-printable 로 실려도 되게
    /// 각 4배) + 메타데이터·경계·헤더.
    static let multipartOverheadAllowance = maxSignatureBytes * 8 + 262_144

    /// 본문 수집 상한. 아카이브 상한이 `Int.max` 근처로 설정돼 있어도 넘치지 않게 한다(넘치면 라우트 등록에서 프로세스가 멈춘다).
    static func collectedBodyLimit(maxArchiveBytes: Int) -> Int {
        let (sum, overflow) = maxArchiveBytes.addingReportingOverflow(multipartOverheadAllowance)
        return overflow ? Int.max : sum
    }

    /// RFC 2045 quoted-printable 디코드: `=XX` 는 한 바이트, 줄 끝의 `=`(소프트 줄바꿈)는 없앤다. 형식이 틀리면 nil.
    static func decodeQuotedPrintable(_ bytes: [UInt8]) -> [UInt8]? {
        func hex(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 0x30...0x39: byte - 0x30
            case 0x41...0x46: byte - 0x41 + 10
            case 0x61...0x66: byte - 0x61 + 10
            default: nil
            }
        }
        var output: [UInt8] = []
        var index = 0
        while index < bytes.count {
            guard bytes[index] == 0x3D else { output.append(bytes[index]); index += 1; continue }
            if index + 1 < bytes.count, bytes[index + 1] == 0x0A { index += 2; continue }
            if index + 2 < bytes.count, bytes[index + 1] == 0x0D, bytes[index + 2] == 0x0A { index += 3; continue }
            guard index + 2 < bytes.count, let high = hex(bytes[index + 1]), let low = hex(bytes[index + 2]) else { return nil }
            output.append(high << 4 | low)
            index += 3
        }
        return output
    }

    /// Content-Disposition의 `name` 파라미터(따옴표 제거). 파일명(name이 아님)은 무시한다.
    static func partName(_ headers: [(String, String)]) -> String? {
        guard let disposition = headerValue(headers, "content-disposition") else { return nil }
        for piece in disposition.split(separator: ";") {
            let kv = piece.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "name" else { continue }
            return kv[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }

    /// 헤더 목록에서 이름(대소문자 무시)으로 값을 찾는다.
    static func headerValue(_ headers: [(String, String)], _ name: String) -> String? {
        headers.first { $0.0.lowercased() == name }?.1
    }

    /// 콘텐츠 주소 스토리지 키(키에 SHA-256을 포함 → 같은 키는 항상 같은 바이트, 불변·멱등).
    static func storageKey(_ coordinates: PublishCoordinates, checksum: String) -> String {
        "\(coordinates.scope.value)/\(coordinates.name.value)/\(coordinates.version.precedenceDescription)/source-archive-\(checksum).zip"
    }

    /// 발행 영속 오류 → problem+json(409 중복 / 403 권한).
    static func problem(for error: PublishStoreError, instance: String) -> RegistryProblem {
        switch error {
        case .duplicateVersion:
            return .conflict(detail: "이 버전은 이미 발행되었습니다(재발행 불가).", instance: instance)
        case .organizationRequired:
            return .forbidden(detail: "토큰이 조직에 속해 있지 않아 새 패키지를 발행할 수 없습니다.", instance: instance)
        case .planLimitExceeded:
            return .forbidden(detail: "요금제 한도", instance: instance)
        case .scopeForbidden:
            return .forbidden(detail: "이 스코프에 발행할 권한이 없습니다.", instance: instance)
        case let .signingPolicyRejected(reason):
            return .forbidden(detail: reason.detail, instance: instance)
        case .signingPolicyChanged:
            return .conflict(detail: "서명을 검증하는 동안 조직의 서명 정책이 바뀌었습니다. 다시 발행하세요.", instance: instance)
        case .supplyChainEvidencePending:
            return .conflict(detail: "발행에 필요한 공급망 증거가 준비되지 않았습니다. 최신 증거를 준비한 뒤 다시 발행하세요.", instance: instance)
        case .supplyChainPolicyRejected:
            return .forbidden(detail: "공급망 정책을 충족하지 않아 발행이 거부되었습니다.", instance: instance)
        case .artifactBusy:
            return .conflict(detail: "아티팩트를 현재 발행할 수 없습니다.", instance: instance)
        }
    }
}

/// `MultipartParser` 콜백이 채우는 가변 누적기. 파서 콜백은 `@Sendable`가 아니고 `execute`가 **동기적으로**
/// 호출하므로(동시 실행 없음) 참조 타입에 모아도 안전하다.
private final class MultipartAccumulator {
    var parts: [(headers: [(String, String)], body: ByteBuffer)] = []
    var headers: [(String, String)] = []
    var body = ByteBuffer()

    func completePart() {
        parts.append((headers, body))
        headers = []
        body = ByteBuffer()
    }
}
