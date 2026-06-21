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
    /// SE-0391 multipart 필드(`source-archive`는 필수, 나머지는 Phase 3에서 선택·미사용). 필드명은 대소문자
    /// 구분이며 하이픈을 포함하므로 CodingKeys로 매핑한다.
    struct PublishForm: Content {
        var sourceArchive: File
        enum CodingKeys: String, CodingKey { case sourceArchive = "source-archive" }
    }

    func boot(routes: any RoutesBuilder) throws {
        // body 수집 상한은 ArchiveLimits.default.maxArchiveBytes(200 MiB)와 정렬한다(Vapor ByteCount "mb"=1024²).
        // 초과 업로드는 핸들러 진입 전에 413으로 끊긴다(스트리밍 조기 차단). 세밀한 구조 한도(파일 수·압축비
        // 등)는 ArchiveValidator가 추가로 강제한다.
        routes.grouped(AuthGuard(require: .write))
            .on(.PUT, ":scope", ":name", ":version", body: .collect(maxSize: "200mb"), use: publish)
    }

    func publish(_ req: Request) async throws -> Response {
        let path = req.url.path
        let coordinates = try Self.coordinates(req)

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

        let archiveBytes = try Self.sourceArchiveBytes(req)

        // 구조 검증(무압축해제) + 매니페스트 추출 — deflate는 실 zlib으로 inflate-verify한다.
        let validated: ValidatedArchive
        do {
            validated = try ArchiveValidator.validate(archiveBytes, inflate: ZlibInflate.zipInflate)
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

        // 콘텐츠 주소 키로 immutable put(같은 키 = 같은 바이트 → 멱등). 스토리지 오류는 일반 500.
        do {
            try await artifactStore.put(storageKey: storageKey, bytes: archiveBytes, contentType: "application/zip")
        } catch {
            req.logger.error("아티팩트 저장 실패 (key=\(storageKey)): \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        // 영속(한 트랜잭션). 중복 버전 등은 PublishStoreError로 매핑한다.
        do {
            try await publishStore.publish(PublishInput(
                coordinates: coordinates,
                identity: identity,
                checksum: checksum,
                byteSize: archiveBytes.count,
                storageKey: storageKey,
                manifests: manifests
            ))
        } catch let error as PublishStoreError {
            throw RegistryAbort(Self.problem(for: error, instance: path))
        } catch {
            // 영속 계층의 예기치 못한 오류(전이적 DB 오류 등)는 내부 정보 노출 없이 일관된 500으로 매핑한다
            // (계약상 모든 발행 실패는 problem+json). 원 오류는 진단용으로만 로깅한다.
            req.logger.error("발행 영속 실패 (\(coordinates.scope.value)/\(coordinates.name.value)@\(coordinates.version.precedenceDescription)): \(String(reflecting: error))")
            throw RegistryAbort(.internalServerError(instance: path))
        }

        // 201 Created + Location(절대 릴리스 URL). base URL은 라우트가 소유한다.
        let base = try req.registryBaseURL()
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

    // MARK: - Helpers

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

    /// multipart 본문에서 `source-archive` 파일 바이트를 꺼낸다(부재/형식오류 → 422).
    static func sourceArchiveBytes(_ req: Request) throws -> [UInt8] {
        let form: PublishForm
        do {
            form = try req.content.decode(PublishForm.self)
        } catch let abort as any AbortError {
            // 잘못된 Content-Type(예: multipart/form-data 아님 → 415)은 상태를 **보존**해 전파한다 —
            // 모든 디코드 실패를 422로 뭉개면 415가 잘못된 422로 둔갑한다.
            throw abort
        } catch {
            // multipart이되 source-archive 필드 부재/형식오류(DecodingError 등) → 422.
            throw RegistryAbort(.unprocessableEntity(
                detail: "multipart/form-data 본문에 'source-archive' 파일 필드가 필요합니다.",
                instance: req.url.path
            ))
        }
        return Array(form.sourceArchive.data.readableBytesView)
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
        case .scopeForbidden:
            return .forbidden(detail: "이 스코프에 발행할 권한이 없습니다.", instance: instance)
        }
    }
}
