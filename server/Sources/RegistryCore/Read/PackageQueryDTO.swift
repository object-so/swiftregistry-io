import Foundation

// MARK: - 목록(listReleases)

/// `GET /{scope}/{name}` 결과. SE-0292의 `releases`는 **버전 문자열을 키**로 하는 OBJECT이며, 각 값은
/// 절대 `url`(옵션)과 `problem`(옵션)을 갖는다. 라우트는 `item.version.precedenceDescription`을 키로,
/// 값의 `url`을 base URL + `scope`/`name`/`version`으로 구성하고(base는 라우트가 소유), yanked면 값에
/// `problem`(410)을 단다. `releases`는 latest/successor/predecessor 도출의 진실원이다.
public struct ReleaseListResult: Sendable, Equatable {
    public let scope: String
    public let name: String
    /// SemVer precedence **내림차순**(newest-first).
    public let releases: [ReleaseListItem]
    /// `Link rel="latest-version"`. non-yanked 중 최고 precedence(stable 우선). 전부 yanked인 비정상
    /// 데이터에서만 nil — 라우트는 그때 latest Link를 생략한다.
    public let latestVersion: SemanticVersion?

    /// 인가된 패키지의 서버 관리 저장소 매핑.
    public let canonicalRepositoryURL: String?
    /// 최신 비-yank 릴리스 metadata에 저장된 원문 URL 목록.
    public let repositoryURLs: [String]

    public init(scope: String, name: String, releases: [ReleaseListItem], latestVersion: SemanticVersion?,
                canonicalRepositoryURL: String? = nil, repositoryURLs: [String] = []) {
        self.scope = scope
        self.name = name
        self.releases = releases
        self.canonicalRepositoryURL = canonicalRepositoryURL
        self.repositoryURLs = repositoryURLs
        self.latestVersion = latestVersion
    }
}

/// 목록 내 한 릴리스 행. `releases[url]` 값으로 직렬화되며 yanked면 inline `problem`(410)을 단다.
/// 라우트는 `result.scope`/`result.name` + `version`(+ base URL)로 이 행의 절대 URL을 구성한다.
public struct ReleaseListItem: Sendable, Equatable {
    /// precedence-comparable 버전. 라우트가 직렬화하는 문자열은 `version.precedenceDescription`이며,
    /// 저장 버전이 precedence 정규형(build 메타데이터 없음)이라 URL path segment와 정확히 일치한다.
    public let version: SemanticVersion
    /// yanked면 렌더러가 `problem: {status:410, title:"Gone", ...}`를 emit한다(행은 목록에 유지).
    public let isYanked: Bool
    /// 정렬 tie-break/published 표시용(Release.created_at).
    public let createdAt: Date?

    public init(version: SemanticVersion, isYanked: Bool, createdAt: Date?) {
        self.version = version
        self.isYanked = isYanked
        self.createdAt = createdAt
    }
}

// MARK: - 메타데이터(release)

/// `GET /{scope}/{name}/{version}` 결과. `resources`/`metadata`는 Phase 2에서 비어 있을 수 있으나
/// 라우트는 키를 반드시 emit한다(빈 배열 `[]`/빈 객체 `{}`, 키 생략 금지). 형제 정렬 버전을 carry해
/// 라우트가 latest/successor/predecessor Link와 410 매핑(`isYanked`)을 도출한다.
///
/// 이웃 도출 규약: `siblings`는 precedence 내림차순 **전체**(yanked 포함, 플래그됨)다. 라우트는 그
/// 안에서 `version`을 찾고, successor(직상위)·predecessor(직하위) Link는 **non-yanked** 형제로만
/// 고른다(yanked로 유도 금지). `latestVersion`은 non-yanked 최고 precedence다(전부 yanked면 nil).
public struct ReleaseDetail: Sendable, Equatable {
    /// 패키지 식별자(`scope.name`).
    public let id: PackageIdentifier
    /// 이 릴리스 버전(precedence 정규형 — 렌더 시 URL path segment와 일치).
    public let version: SemanticVersion
    /// yanked 여부 → 라우트가 410 Gone(`RegistryReadError.releaseGone`)으로 매핑.
    public let isYanked: Bool
    /// `published`/날짜 표시용(Release.created_at).
    public let publishedAt: Date?
    /// `resources[]`. Phase 2: 비어 있을 수 있음(업로드 소스 없음). source_archive Artifact에서 매핑.
    public let resources: [ReleaseResource]
    /// 자유형 메타데이터. Phase 2: 빈 `{}`(키 유지).
    public let metadata: ReleaseMetadata
    /// `Digest: sha-256=<base64>` 도출용 소스 아카이브 무결성(없으면 nil → 라우트는 Digest 헤더 생략).
    public let sourceArchiveDigest: ArtifactDigest?
    /// 형제 릴리스 전체(precedence 내림차순, yanked 포함·플래그됨). successor/predecessor Link는
    /// 라우트가 non-yanked 형제로만 고른다(yanked로 유도하지 않도록 isYanked를 보존).
    public let siblings: [ReleaseListItem]
    /// non-yanked 최고 precedence(latest-version Link). 전부 yanked면 nil.
    public let latestVersion: SemanticVersion?

    public init(
        id: PackageIdentifier,
        version: SemanticVersion,
        isYanked: Bool,
        publishedAt: Date?,
        resources: [ReleaseResource],
        metadata: ReleaseMetadata,
        sourceArchiveDigest: ArtifactDigest?,
        siblings: [ReleaseListItem],
        latestVersion: SemanticVersion?
    ) {
        self.id = id
        self.version = version
        self.isYanked = isYanked
        self.publishedAt = publishedAt
        self.resources = resources
        self.metadata = metadata
        self.sourceArchiveDigest = sourceArchiveDigest
        self.siblings = siblings
        self.latestVersion = latestVersion
    }
}

/// SE-0391 리소스 서명의 전송 표현.
public struct ResourceSigning: Encodable, Sendable, Equatable {
    public let signatureBase64Encoded: String
    public let signatureFormat: String
    public init(signatureBase64Encoded: String, signatureFormat: String) {
        self.signatureBase64Encoded = signatureBase64Encoded; self.signatureFormat = signatureFormat
    }
}

/// `resources[]` 항목. 서명된 릴리스만 `signing`을 제공한다.
public struct ReleaseResource: Sendable, Equatable {
    /// 예: "source-archive".
    public let name: String
    /// MIME 타입(예: "application/zip").
    public let type: String
    /// 소문자 SHA-256 hex(Artifact.checksum 그대로).
    public let checksum: String
    /// `int64` 컬럼이므로 이식성 위해 Int64.
    public let byteSize: Int64

    public let signing: ResourceSigning?

    public init(name: String, type: String, checksum: String, byteSize: Int64, signing: ResourceSigning? = nil) {
        self.name = name
        self.type = type
        self.checksum = checksum
        self.byteSize = byteSize
        self.signing = signing
    }
}

/// 검증된 JSON 객체 원문. 재인코딩하지 않아 키 순서·숫자·추가 필드를 보존한다.
public struct ReleaseMetadata: Sendable, Equatable {
    public let rawJSON: String
    public static let empty = ReleaseMetadata(rawJSON: "{}")

    public var repositoryURLs: [String] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(rawJSON.utf8)) as? [String: Any] else { return [] }
        return object["repositoryURLs"] as? [String] ?? []
    }
    // 영속 계층은 검증된 게시 원문만 저장한다.
    init(rawJSON: String) { self.rawJSON = rawJSON }
}

/// 소스 아카이브 무결성. hex와 base64를 모두 노출해 `Digest`(base64)·`resources.checksum`(hex)을
/// 단일 소스로 렌더한다(재해시 없음 — `Checksum.sha256HexToBase64`로 변환).
public struct ArtifactDigest: Sendable, Equatable {
    /// 소문자 SHA-256 hex(64자).
    public let sha256Hex: String
    public let byteSize: Int64

    public init(sha256Hex: String, byteSize: Int64) {
        self.sha256Hex = sha256Hex
        self.byteSize = byteSize
    }

    /// `Digest: sha-256=<base64>` 의 base64 부분. 저장 hex를 디코드(재해시 안 함). 이론상 Artifact
    /// CHECK가 hex를 보장하므로 nil이 아니지만, nil이면 라우트는 Digest 헤더를 생략한다.
    public var sha256Base64: String? { Checksum.sha256HexToBase64(sha256Hex) }
}

// MARK: - 매니페스트(manifests)

/// `GET .../Package.swift` 결과 집합. 기본(default) 매니페스트 + 버전별 alternates를 carry한다.
/// SE-0292 §4.3: `?swift-version=X` 요청은 **정확히** `Package@swift-X.swift` 파일명과 일치하는
/// alternate가 있으면 그 본문(200), 없으면 무버전 `Package.swift`로 **303** 리다이렉트한다(best-match
/// 아님). 라우트가 이 정확 매칭/303/alternate Link emit을 수행한다.
public struct ManifestSet: Sendable, Equatable {
    public let scope: String
    public let name: String
    public let version: SemanticVersion
    /// yanked 여부 → 라우트가 410 Gone으로 매핑할 수 있게 전달(DAL은 throw 하지 않는다).
    public let isYanked: Bool
    /// 무버전 기본 Package.swift(항상 1개).
    public let defaultManifest: ManifestContent
    /// 버전별 매니페스트(Package@swift-X.swift). swift-tools-version **오름차순**으로 정렬되어
    /// alternate Link emit 순서가 결정적이다(정확 매칭은 filename 기준, 정렬은 표시 순서일 뿐).
    public let alternates: [ManifestAlternate]

    public init(scope: String, name: String, version: SemanticVersion, isYanked: Bool, defaultManifest: ManifestContent, alternates: [ManifestAlternate]) {
        self.scope = scope
        self.name = name
        self.version = version
        self.isYanked = isYanked
        self.defaultManifest = defaultManifest
        self.alternates = alternates
    }
}

/// 매니페스트 본문. content-type은 `text/x-swift`. byteCount로 Content-Length를 계산한다.
public struct ManifestContent: Sendable, Equatable {
    /// 매니페스트 원문(인라인 TEXT). 렌더러가 UTF-8 바이트로 직렬화.
    public let text: String
    /// 응답 파일명(Content-Disposition). 기본은 "Package.swift", alternate는 "Package@swift-X.swift".
    public let filename: String

    public init(text: String, filename: String) {
        self.text = text
        self.filename = filename
    }

    /// `Content-Length` = UTF-8 바이트 수.
    public var byteCount: Int { text.utf8.count }
}

/// 버전별 alternate 매니페스트(SE-0292 §4.3 Link rel="alternate").
/// `swiftToolsVersion`은 매니페스트가 **선언한** tools 버전(verbatim, 예: "4.0")으로 Link의
/// `swift-tools-version` 속성과 303 best-match 키로 쓰인다. `filename`(=`content.filename`)은 아카이브
/// 내 **실제 파일명**(예: "Package@swift-4.swift")으로, 선언 버전과 다를 수 있어 합성하지 않고 보존한다.
public struct ManifestAlternate: Sendable, Equatable {
    /// 선언된 swift-tools-version verbatim(예: "4.0").
    public let swiftToolsVersion: String
    public let content: ManifestContent

    public init(swiftToolsVersion: String, content: ManifestContent) {
        self.swiftToolsVersion = swiftToolsVersion
        self.content = content
    }

    /// 실제 매니페스트 파일명(`content.filename` 단일 소스 — Link filename 속성·Content-Disposition 공용).
    public var filename: String { content.filename }
}

// MARK: - 소스 아카이브(sourceArchive)

/// 소스 아카이브 다운로드(§4.4)를 구동하는 **서버 전용** 디스크립터. `storageKey`는 객체 스토리지
/// 내부 값이라 클라이언트 와이어 DTO(ReleaseDetail/ReleaseResource)에 절대 넣지 않으며, 이 타입은
/// **Encodable이 아니다**(직렬화 안 됨) — 라우트가 ArtifactStore fetch + Digest/Content-Length 헤더
/// 구성에만 소비한다. checksum은 소문자 SHA-256 hex(저장값 그대로), byteSize는 int64 이식형.
public struct SourceArchiveDescriptor: Sendable, Equatable {
    /// 객체 스토리지 버킷 키(S3 getObject 키). **클라이언트 비노출.**
    public let storageKey: String
    /// 소문자 SHA-256 hex(64자). `Digest: sha-256=<base64>` 도출원이며 resources[].checksum과 동일 바이트.
    public let checksum: String
    /// 아카이브 전체 바이트 수(Content-Length on 200).
    public let byteSize: Int64

    public let visibility: PackageVisibility
    public let signing: ResourceSigning?

    public init(storageKey: String, checksum: String, byteSize: Int64, visibility: PackageVisibility, signing: ResourceSigning? = nil) {
        self.storageKey = storageKey
        self.checksum = checksum
        self.byteSize = byteSize
        self.visibility = visibility
        self.signing = signing
    }

    /// `Digest: sha-256=<base64>`의 base64 부분(저장 hex 디코드, 재해시 없음). nil이면 라우트가 Digest 생략.
    public var sha256Base64: String? { Checksum.sha256HexToBase64(checksum) }
}

// MARK: - 식별자(findIdentifiers)

/// `GET /identifiers?url=...` 결과. `identifiers`는 JSON ARRAY(이름 그대로). Phase 2는 0/1개.
public struct IdentifiersResult: Sendable, Equatable {
    /// 매칭된 패키지 식별자(`scope.name`). 0개면 라우트가 `.identifierNotFound`로 매핑.
    public let identifiers: [PackageIdentifier]

    public init(identifiers: [PackageIdentifier]) {
        self.identifiers = identifiers
    }
}
