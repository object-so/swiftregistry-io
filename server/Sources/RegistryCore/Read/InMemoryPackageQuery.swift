import Foundation

/// 메모리 고정 데이터로 ``PackageQuery``를 구현하는 **순수**(Foundation-only) 스텁. DB/Vapor 없는
/// 라우트 테스트(CI에 Postgres/MinIO 없음)가 주입한다. ``FluentPackageQuery``와 동일한
/// ``ReleaseOrdering`` 로직을 공유해 두 구현의 동작 동치를 보장한다.
///
/// 픽스처의 버전 문자열은 조회 시 `SemanticVersion`으로 파싱하며(실패는 throw — `try!` 없음),
/// 픽스처는 precedence가 겹치지 않는 서로 다른 버전을 담아야 한다(정렬 결정성 전제).
public struct InMemoryPackageQuery: PackageQuery {
    /// 한 패키지 픽스처.
    public struct PackageFixture: Sendable {
        public let scope: String
        public let name: String
        /// ``RepositoryURL/canonical`` 정규형(역방향 조회 키).
        public let canonicalURL: String?
        public let releases: [ReleaseFixture]
        /// 공개 범위. 기본 **public** — 기존 픽스처가 익명 read 가능하도록(테스트 회귀 방지).
        public let visibility: PackageVisibility
        /// 소유 조직 id(read 인가 predicate에 넘겨 private 멤버십 판정에 쓴다). public 픽스처엔 무의미(기본 임의값).
        public let ownerOrganizationID: UUID
        /// 소유 조직 slug(#183 Part1 deny 감사 귀속 라벨). private 픽스처에서 설정. 기본은 빈 문자열.
        public let ownerOrganizationSlug: String
        /// Explicit fixture grants; unlike the DB implementation this is a fixed test snapshot.
        public let authorizedPrincipals: [PackagePrincipal]

        public init(scope: String, name: String, canonicalURL: String? = nil, releases: [ReleaseFixture],
                    visibility: PackageVisibility = .public, ownerOrganizationID: UUID = UUID(),
                    ownerOrganizationSlug: String = "", authorizedPrincipals: [PackagePrincipal] = []) {
            self.scope = scope
            self.name = name
            self.canonicalURL = canonicalURL
            self.releases = releases
            self.visibility = visibility
            self.ownerOrganizationID = ownerOrganizationID
            self.ownerOrganizationSlug = ownerOrganizationSlug
            self.authorizedPrincipals = authorizedPrincipals
        }
    }

    /// 한 릴리스 픽스처.
    public struct ReleaseFixture: Sendable {
        /// precedence 정규형 버전 문자열.
        public let version: String
        public let isYanked: Bool
        public let createdAt: Date
        public let sourceArchive: ArtifactDigest?
        /// source_archive 객체 스토리지 키(있으면 §4.4 다운로드 가능; 없으면 `.artifactNotFound`).
        public let sourceArchiveStorageKey: String?
        public let metadata: ReleaseMetadata
        public let signing: ResourceSigning?
        public let manifests: [ManifestDocFixture]

        public init(version: String, isYanked: Bool, createdAt: Date, sourceArchive: ArtifactDigest?,
                    sourceArchiveStorageKey: String? = nil, manifests: [ManifestDocFixture], signing: ResourceSigning? = nil, metadata: ReleaseMetadata = .empty) {
            self.version = version
            self.isYanked = isYanked
            self.createdAt = createdAt
            self.sourceArchive = sourceArchive
            self.sourceArchiveStorageKey = sourceArchiveStorageKey
            self.metadata = metadata
            self.signing = signing
            self.manifests = manifests
        }
    }

    /// 한 매니페스트 문서 픽스처(`swiftToolsVersion == nil`이면 기본 Package.swift).
    /// `swiftToolsVersion`은 선언값 verbatim(예: "4.0"), `filename`은 실제 파일명 verbatim
    /// (예: "Package@swift-4.swift") — 둘은 다를 수 있다(SE-0292 §4.3).
    public struct ManifestDocFixture: Sendable {
        public let swiftToolsVersion: String?
        public let filename: String
        public let content: String

        public init(swiftToolsVersion: String?, filename: String, content: String) {
            self.swiftToolsVersion = swiftToolsVersion
            self.filename = filename
            self.content = content
        }
    }

    private let packages: [PackageFixture]
    public init(packages: [PackageFixture]) { self.packages = packages }

    public func listReleases(scope: String, name: String, authorization: ReadAuthorization) async throws -> ReleaseListResult {
        let scope = try ReadParse.scope(scope)
        let name = try ReadParse.name(name)
        let package = try locate(scope, name, authorization)
        let items = try sortedItems(package)
        let latest = ReleaseOrdering.selectLatest(items)
        let metadata = package.releases.first { $0.version == latest?.precedenceDescription }?.metadata
        return ReleaseListResult(scope: scope.value, name: name.value, releases: items, latestVersion: latest,
                                 canonicalRepositoryURL: package.canonicalURL, repositoryURLs: metadata?.repositoryURLs ?? [])
    }


    /// #183 Part1 감사 프로브 — 인가 무시하고 존재하는 픽스처의 소유 org(id·slug)를 돌려준다(없으면 nil).
    public func packageOwner(scope: String, name: String) async -> PackageOwner? {
        guard let pkg = packages.first(where: { $0.scope == scope && $0.name == name }) else { return nil }
        return PackageOwner(organizationID: pkg.ownerOrganizationID, organizationSlug: pkg.ownerOrganizationSlug)
    }

    public func release(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> ReleaseDetail {
        let scope = try ReadParse.scope(scope)
        let name = try ReadParse.name(name)
        let version = try ReadParse.version(version)
        let package = try locate(scope, name, authorization)
        let items = try sortedItems(package)
        guard let match = items.first(where: { $0.version == version }) else { throw RegistryReadError.versionNotFound }

        let fixture = try release(in: package, version: version)
        var resources: [ReleaseResource] = []
        if let digest = fixture.sourceArchive {
            resources.append(ReleaseResource(name: "source-archive", type: "application/zip", checksum: digest.sha256Hex, byteSize: digest.byteSize, signing: fixture.signing))
        }
        return ReleaseDetail(
            id: PackageIdentifier(scope: scope, name: name),
            version: match.version, isYanked: match.isYanked, publishedAt: match.createdAt,
            resources: resources, metadata: fixture.metadata, sourceArchiveDigest: fixture.sourceArchive,
            siblings: items, latestVersion: ReleaseOrdering.selectLatest(items)
        )
    }

    public func manifests(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> ManifestSet {
        let scope = try ReadParse.scope(scope)
        let name = try ReadParse.name(name)
        let version = try ReadParse.version(version)
        let package = try locate(scope, name, authorization)
        let fixture = try release(in: package, version: version)
        guard let defaultDoc = fixture.manifests.first(where: { $0.swiftToolsVersion == nil }) else {
            throw RegistryReadError.manifestNotFound
        }
        let alternates = fixture.manifests
            .compactMap { doc -> ManifestAlternate? in
                guard let tools = doc.swiftToolsVersion else { return nil }
                return ManifestAlternate(swiftToolsVersion: tools, content: ManifestContent(text: doc.content, filename: doc.filename))
            }
            .sorted { ReleaseOrdering.toolsVersionAscending($0.swiftToolsVersion, $1.swiftToolsVersion) }
        return ManifestSet(
            scope: scope.value, name: name.value, version: version, isYanked: fixture.isYanked,
            defaultManifest: ManifestContent(text: defaultDoc.content, filename: defaultDoc.filename),
            alternates: alternates
        )
    }

    public func sourceArchive(scope: String, name: String, version: String, authorization: ReadAuthorization) async throws -> SourceArchiveDescriptor {
        let scope = try ReadParse.scope(scope)
        let name = try ReadParse.name(name)
        let version = try ReadParse.version(version)
        let package = try locate(scope, name, authorization)
        let fixture = try release(in: package, version: version)   // throws .versionNotFound
        guard let digest = fixture.sourceArchive, let storageKey = fixture.sourceArchiveStorageKey else {
            throw RegistryReadError.artifactNotFound
        }
        return SourceArchiveDescriptor(storageKey: storageKey, checksum: digest.sha256Hex, byteSize: digest.byteSize, visibility: package.visibility, signing: fixture.signing)
    }

    public func findIdentifiers(url: String, authorization: ReadAuthorization) async throws -> IdentifiersResult {
        let canonical: String
        do { canonical = try RepositoryURL(url).canonical } catch { throw RegistryReadError.invalidURL }
        guard let package = packages.first(where: { $0.canonicalURL == canonical }),
              allows(package, authorization) else {
            // 미인가 private은 매핑 부재와 동일한 404(.identifierNotFound) — 존재/소유 노출 방지.
            throw RegistryReadError.identifierNotFound
        }
        return IdentifiersResult(identifiers: [PackageIdentifier(scope: try Scope(package.scope), name: try PackageName(package.name))])
    }

    // MARK: - helpers

    private func locate(_ scope: Scope, _ name: PackageName, _ authorization: ReadAuthorization) throws -> PackageFixture {
        guard let package = packages.first(where: { $0.scope == scope.value && $0.name == name.value }),
              allows(package, authorization) else {
            // 미인가 private은 부재와 동일한 404(.packageNotFound) — 존재 노출 방지(anti-enumeration).
            throw RegistryReadError.packageNotFound
        }
        return package
    }

    private func allows(_ package: PackageFixture, _ authorization: ReadAuthorization) -> Bool {
        if package.visibility == .public { return true }
        if let principal = authorization.principal {
            return package.ownerOrganizationID == principal.organizationID && package.authorizedPrincipals.contains(principal)
        }
        return authorization.isAllowed(package.visibility, package.ownerOrganizationID)
    }

    /// 픽스처 릴리스를 precedence 내림차순 `ReleaseListItem`으로 변환·정렬한다(버전 파싱 throw 가능).
    private func sortedItems(_ package: PackageFixture) throws -> [ReleaseListItem] {
        try package.releases
            .map { ReleaseListItem(version: try SemanticVersion($0.version), isYanked: $0.isYanked, createdAt: $0.createdAt) }
            .sorted { ReleaseOrdering.precedenceDescending($0.version, $1.version, $0.createdAt, $1.createdAt) }
    }

    private func release(in package: PackageFixture, version: SemanticVersion) throws -> ReleaseFixture {
        guard let fixture = try package.releases.first(where: { try SemanticVersion($0.version) == version }) else {
            throw RegistryReadError.versionNotFound
        }
        return fixture
    }
}
