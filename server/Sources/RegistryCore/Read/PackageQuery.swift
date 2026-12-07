import Foundation

/// 읽기 전용 패키지 조회 추상화(SE-0292 read-path). RegistryCore가 HTTP/Vapor에 비의존하도록,
/// 라우트 핸들러(이후 PR)와 그 테스트가 주입 가능한 인터페이스로 사용한다. 실제 구현은 Fluent 기반
/// ``FluentPackageQuery``이며, DB 없는 CI 라우트 테스트는 순수 ``InMemoryPackageQuery`` 스텁을 쓴다.
///
/// 모든 메서드는 도메인 의미만 반환·throw 한다(``RegistryReadError``). 결과 DTO는 **Vapor-free /
/// Fluent-free / Sendable** 이며, 상태 코드·헤더·media type·**절대 URL 구성**(base URL 주입)은
/// RegistryAPI 라우트 계층의 책임이다. SE-0292 §4.1의 `releases`는 **버전 문자열을 키**로 하고 각 값에
/// 절대 `url`(옵션)·`problem`(옵션)을 두므로, 라우트가 `version`을 키로, 설정된 base + `scope`/`name`/
/// `version`으로 값의 `url`을 구성한다(DAL은 base를 모른다).
///
/// 결정성: 목록/형제 버전은 SemVer **precedence 내림차순**(newest-first)으로 정렬되어 반환되어
/// 라우트가 재정렬 없이 latest/successor/predecessor를 도출한다. yanked는 목록에는 포함하되
/// (inline problem) latest 선정에서는 제외한다.
public protocol PackageQuery: Sendable {
    /// 한 패키지의 모든 릴리스를 SemVer precedence 내림차순으로 반환한다(yanked 포함, 플래그됨).
    /// `GET /{scope}/{name}` 의 데이터 소스.
    /// - Throws: `.invalidScope`/`.invalidName`(구문), `.packageNotFound`(패키지 없음).
    func listReleases(scope: String, name: String, authorization: ReadAuthorization) async throws -> ReleaseListResult

    /// 한 릴리스의 메타데이터를 반환한다(`resources`/`metadata`는 Phase 2에서 비어 있을 수 있음).
    /// `GET /{scope}/{name}/{version}` 의 데이터 소스. yanked 릴리스도 `isYanked=true`로 반환하며
    /// 410 Gone 매핑은 라우트가 수행한다(DAL은 `.releaseGone`을 직접 throw 하지 않는다).
    /// - Throws: `.invalidScope`/`.invalidName`/`.invalidVersion`(구문),
    ///   `.packageNotFound`, `.versionNotFound`.
    func release(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> ReleaseDetail

    func releaseEvidence(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> ReleaseEvidenceSummary?

    /// 한 릴리스의 매니페스트(기본 Package.swift + 버전별 alternates)를 반환한다.
    /// `GET /{scope}/{name}/{version}/Package.swift[?swift-version=X]` 의 데이터 소스.
    /// 라우트는 정확 매칭 실패 시 best-match로 303 fallback을, 각 alternate로 Link rel="alternate"를
    /// 구성한다. alternates는 swift-tools-version 오름차순으로 정렬되어 best-match가 결정적이다.
    /// - Throws: `.invalidScope`/`.invalidName`/`.invalidVersion`(구문),
    ///   `.packageNotFound`, `.versionNotFound`, `.manifestNotFound`(기본 매니페스트 부재).
    func manifests(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> ManifestSet

    /// 한 릴리스의 소스 아카이브 다운로드 디스크립터(storageKey/checksum/byteSize)를 반환한다.
    /// `GET /{scope}/{name}/{version}.zip`(§4.4)의 데이터 소스. yanked 여부는 라우트가 별도로
    /// `release(...)`로 확인하므로 여기서는 다루지 않고, 아카이브 행 자체의 존재만 책임진다.
    /// - Throws: `.invalidScope`/`.invalidName`/`.invalidVersion`(구문), `.packageNotFound`,
    ///   `.versionNotFound`, `.artifactNotFound`(source_archive Artifact 부재).
    func sourceArchive(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> SourceArchiveDescriptor

    /// 저장소 URL → 패키지 식별자 역방향 조회. 입력은 ``RepositoryURL``로 정규화 후 canonical 동치
    /// 비교한다(2차 정규화기 금지). 결과는 0개 또는 1개이며(전역 유니크) `identifiers` 배열로 감싼다.
    /// `GET /identifiers?url=...` 의 데이터 소스.
    /// - Parameter url: 클라이언트가 준 raw 저장소 URL(라우트는 query 부재 시 `.missingURLParameter`).
    /// - Throws: `.invalidURL`(파싱/정규화 불가), `.identifierNotFound`(매핑 없음).
    func findIdentifiers(url: String, authorization: ReadAuthorization) async throws -> IdentifiersResult

    /// **감사 전용** — 인가를 무시하고 패키지의 존재와 소유 organization(id·slug)를 돌려준다(#183 Part1). 없으면 nil.
    /// read 경로가 은닉된 private로 `.packageNotFound`를 낸 뒤, 거부 감사(`package.read.denied`)를 **소유 org에 귀속**해
    /// 그 org의 감사 피드에 노출시키기 위한 최소 조회다. 조회 오류는 전달하고 실제 부재만 nil을 반환한다.
    /// - Warning: **인가 판정에 쓰지 마라.** 존재·소유를 우회한다.
    func packageOwner(scope: String, name: String) async throws -> PackageOwner?
}

public extension PackageQuery {
    func releaseEvidence(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> ReleaseEvidenceSummary? {
        nil
    }
}

/// 패키지 소유 organization(감사 귀속용, #183 Part1). `slug`는 비밀이 아니며 AuditEvent의 organizationLabel로 쓴다.
public struct PackageOwner: Sendable, Equatable {
    public let organizationID: UUID
    public let organizationSlug: String

    public init(organizationID: UUID, organizationSlug: String) {
        self.organizationID = organizationID
        self.organizationSlug = organizationSlug
    }
}
