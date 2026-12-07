import FluentKit
import Foundation
import SQLKit

/// ``PackageQuery``의 Fluent 구현. RegistryCore가 Vapor에 비의존하므로 `any Database`만 받는다.
/// 절대 URL 구성에 필요한 base는 DAL이 아니라 라우트가 소유하므로 주입하지 않는다(두 구현의 생성
/// 표면을 동일하게 유지). DB 의존이라 단위 테스트는 env-guarded(Postgres 필요)이고, DB-free 라우트
/// 테스트는 ``InMemoryPackageQuery``를 쓴다. 정렬/선정은 ``ReleaseOrdering`` 공유 로직을 따른다.
public struct FluentPackageQuery: PackageQuery {
    private let database: any Database

    public init(database: any Database) {
        self.database = database
    }

    // MARK: listReleases

    public func listReleases(scope rawScope: String, name rawName: String, authorization: ReadAuthorization) async throws -> ReleaseListResult {
        let scope = try ReadParse.scope(rawScope)
        let name = try ReadParse.name(rawName)
        let package = try await findPackage(scope: scope, name: name, authorization: authorization)

        // version은 문자열 저장이라 DB ORDER BY는 lexical(precedence와 불일치) — SemanticVersion으로 정렬.
        let rows = try await visibleReleases(packageID: package.requireID())

        let items = try rows
            .map { row in ReleaseListItem(version: try SemanticVersion(row.version), isYanked: row.isYanked, createdAt: row.createdAt) }
            .sorted { ReleaseOrdering.precedenceDescending($0.version, $1.version, $0.createdAt, $1.createdAt) }

        let latest = ReleaseOrdering.selectLatest(items)
        let mapping = try await RepositoryMapping.query(on: database)
            .filter(\.$package.$id == package.requireID()).first()
        let metadata = rows.first { $0.version == latest?.precedenceDescription }?.metadataRaw
        return ReleaseListResult(scope: scope.value, name: name.value, releases: items, latestVersion: latest,
                                 canonicalRepositoryURL: mapping?.canonicalURL,
                                 repositoryURLs: metadata.map { ReleaseMetadata(rawJSON: $0).repositoryURLs } ?? [])
    }

    // MARK: release

    public func release(scope rawScope: String, name rawName: String, version rawVersion: String, authorization: ReadAuthorization) async throws -> ReleaseDetail {
        let scope = try ReadParse.scope(rawScope)
        let name = try ReadParse.name(rawName)
        let version = try ReadParse.version(rawVersion)
        let package = try await findPackage(scope: scope, name: name, authorization: authorization)
        let packageID = try package.requireID()

        // 전체 릴리스를 한 번에 가져와 형제 정렬·latest를 도출하고, 요청 버전을 그 안에서 찾는다.
        let rows = try await visibleReleases(packageID: packageID)
        let items = try rows
            .map { row in ReleaseListItem(version: try SemanticVersion(row.version), isYanked: row.isYanked, createdAt: row.createdAt) }
            .sorted { ReleaseOrdering.precedenceDescending($0.version, $1.version, $0.createdAt, $1.createdAt) }

        guard let match = items.first(where: { $0.version == version }) else {
            throw RegistryReadError.versionNotFound
        }
        let latest = ReleaseOrdering.selectLatest(items)

        // source_archive Artifact → resources[] + Digest. Phase 2: 없을 수 있음(빈 배열, nil digest).
        let releaseRow = rows.first { $0.version == version.precedenceDescription }
        var resources: [ReleaseResource] = []
        var digest: ArtifactDigest?
        if let releaseRow, let archive = try await Artifact.query(on: database)
            .filter(\.$release.$id == releaseRow.requireID())
            .filter(\.$kind == .sourceArchive)
            .first() {
            let signature = try await ReleaseSignatureRecord.query(on: database).filter(\.$release.$id == releaseRow.requireID()).first()
            let size = Int64(archive.byteSize)
            resources.append(ReleaseResource(name: "source-archive", type: "application/zip", checksum: archive.checksum, byteSize: size, signing: signature?.signing))
            digest = ArtifactDigest(sha256Hex: archive.checksum, byteSize: size)
        }

        return ReleaseDetail(
            id: PackageIdentifier(scope: scope, name: name),
            version: match.version, isYanked: match.isYanked, publishedAt: match.createdAt,
            resources: resources, metadata: releaseRow?.metadataRaw.map { ReleaseMetadata(rawJSON: $0) } ?? .empty, sourceArchiveDigest: digest,
            siblings: items, latestVersion: latest
        )
    }

    public func releaseEvidence(scope rawScope: String, name rawName: String, version rawVersion: String,
                                authorization: ReadAuthorization) async throws -> ReleaseEvidenceSummary? {
        let scope = try ReadParse.scope(rawScope)
        let name = try ReadParse.name(rawName)
        let version = try ReadParse.version(rawVersion)
        let package = try await findPackage(scope: scope, name: name, authorization: authorization)
        let packageID = try package.requireID()
        let release = try await findRelease(packageID: packageID, version: version)
        guard !release.isYanked else { throw RegistryReadError.releaseGone }
        guard let sql = database as? any SQLDatabase else { return nil }
        let releaseID = try release.requireID()
        guard let row = try await sql.raw("""
            SELECT a.checksum AS archive_sha256, evaluation.detail AS policy_evaluation, r.publish_authorization_kind,
                   EXISTS (
                       SELECT 1 FROM release_provenance e
                       WHERE e.release_id = r.id AND e.archive_sha256 = a.checksum
                   ) AS provenance_verified,
                   EXISTS (
                       SELECT 1 FROM release_provenance e
                       JOIN release_sboms bom ON bom.release_id = e.release_id AND bom.provenance_sha256 = e.document_sha256
                       WHERE e.release_id = r.id AND e.archive_sha256 = a.checksum
                   ) AS sbom_linked
            FROM releases r
            JOIN artifacts a ON a.release_id = r.id AND a.kind = 'source_archive'
            JOIN packages p ON p.id = r.package_id
            JOIN scopes s ON s.id = p.scope_id
            LEFT JOIN audit_events evaluation ON evaluation.id = r.supply_chain_policy_audit_id
                AND evaluation.organization_id = s.organization_id AND evaluation.action = 'publish.supply_chain_policy.evaluated'
                AND evaluation.outcome IN ('success', 'warning')
            WHERE r.id = \(bind: releaseID) AND p.id = \(bind: packageID)
              AND p.scope_id = \(bind: package.$scope.id) AND p.visibility = \(bind: package.visibility.rawValue)
              AND NOT r.is_yanked AND NOT EXISTS (SELECT 1 FROM release_quarantines q WHERE q.release_id = r.id)
            """).first() else { return nil }
        return try .init(publishAuthorization: row.decode(column: "publish_authorization_kind", as: ReleasePublishAuthorization?.self),
            provenanceVerified: row.decode(column: "provenance_verified", as: Bool.self),
            sbomLinked: row.decode(column: "sbom_linked", as: Bool.self), policyEvaluation: .recorded(
                in: row.decode(column: "policy_evaluation", as: String?.self),
                archiveSHA256: row.decode(column: "archive_sha256", as: String.self)))
    }

    // MARK: manifests

    public func manifests(scope rawScope: String, name rawName: String, version rawVersion: String, authorization: ReadAuthorization) async throws -> ManifestSet {
        let scope = try ReadParse.scope(rawScope)
        let name = try ReadParse.name(rawName)
        let version = try ReadParse.version(rawVersion)
        let package = try await findPackage(scope: scope, name: name, authorization: authorization)
        let release = try await findRelease(packageID: try package.requireID(), version: version)

        let docs = try await ManifestDocument.query(on: database).filter(\.$release.$id == release.requireID()).all()
        guard let defaultDoc = docs.first(where: { $0.isDefault }) else {
            throw RegistryReadError.manifestNotFound
        }
        let alternates = docs
            .compactMap { doc -> ManifestAlternate? in
                guard !doc.isDefault, let tools = doc.swiftToolsVersion else { return nil }
                // filename·swiftToolsVersion 모두 저장된 verbatim 값을 보존(합성 금지, SE-0292 §4.3).
                return ManifestAlternate(swiftToolsVersion: tools, content: ManifestContent(text: doc.content, filename: doc.filename))
            }
            .sorted { ReleaseOrdering.toolsVersionAscending($0.swiftToolsVersion, $1.swiftToolsVersion) }

        return ManifestSet(
            scope: scope.value, name: name.value, version: version, isYanked: release.isYanked,
            defaultManifest: ManifestContent(text: defaultDoc.content, filename: defaultDoc.filename),
            alternates: alternates
        )
    }

    // MARK: sourceArchive (§4.4 다운로드 디스크립터 — storageKey 포함, 와이어 비노출)

    public func sourceArchive(scope rawScope: String, name rawName: String, version rawVersion: String, authorization: ReadAuthorization) async throws -> SourceArchiveDescriptor {
        let scope = try ReadParse.scope(rawScope)
        let name = try ReadParse.name(rawName)
        let version = try ReadParse.version(rawVersion)
        let package = try await findPackage(scope: scope, name: name, authorization: authorization)
        let release = try await findRelease(packageID: try package.requireID(), version: version)
        guard let archive = try await Artifact.query(on: database)
            .filter(\.$release.$id == release.requireID())
            .filter(\.$kind == .sourceArchive)
            .first() else {
            throw RegistryReadError.artifactNotFound
        }
        let signature = try await ReleaseSignatureRecord.query(on: database).filter(\.$release.$id == release.requireID()).first()
        return SourceArchiveDescriptor(storageKey: archive.storageKey, checksum: archive.checksum, byteSize: Int64(archive.byteSize), visibility: package.visibility, signing: signature?.signing)
    }

    // MARK: findIdentifiers (reverse lookup)

    public func findIdentifiers(url raw: String, authorization: ReadAuthorization) async throws -> IdentifiersResult {
        // 2차 정규화기 도입 금지: RepositoryURL(raw).canonical로 exact match. 파싱 실패 → invalidURL.
        let canonical: String
        do {
            canonical = try RepositoryURL(raw).canonical
        } catch {
            throw RegistryReadError.invalidURL
        }
        guard let mapping = try await RepositoryMapping.query(on: database)
            .filter(\.$canonicalURL == canonical)
            .first() else {
            throw RegistryReadError.identifierNotFound
        }
        guard let package = try await Package.query(on: database)
            .filter(\.$id == mapping.$package.id)
            .with(\.$scope)
            .first(),
              try await authorization.allows(visibility: package.visibility, ownerOrgID: package.scope.$organization.id,
                                             packageID: package.requireID(), on: database) else {
            // 미인가 private은 매핑 부재와 동일한 404(.identifierNotFound) — 존재/소유 노출 방지.
            throw RegistryReadError.identifierNotFound
        }
        let id = PackageIdentifier(scope: try Scope(package.scope.name), name: try PackageName(package.name))
        return IdentifiersResult(identifiers: [id])
    }

    // MARK: - helpers (parse 매핑은 ``ReadParse`` 공유)

    private func findPackage(scope: Scope, name: PackageName, authorization: ReadAuthorization) async throws -> Package {
        guard let scopeRow = try await PackageScope.query(on: database).filter(\.$name == scope.value).first() else {
            throw RegistryReadError.packageNotFound
        }
        guard let package = try await Package.query(on: database)
            .filter(\.$scope.$id == scopeRow.requireID())
            .filter(\.$name == name.value)
            .first(),
              try await authorization.allows(visibility: package.visibility, ownerOrgID: scopeRow.$organization.id,
                                             packageID: package.requireID(), on: database) else {
            // 미인가 private은 부재와 동일한 404(.packageNotFound) — 존재 노출 방지(anti-enumeration).
            throw RegistryReadError.packageNotFound
        }
        return package
    }


    /// #183 Part1 감사 프로브 — 인가 무시하고 패키지 존재+소유 org(id·slug)를 조회한다(없으면 nil). 조회 오류는 호출자에게 전달한다.
    public func packageOwner(scope: String, name: String) async throws -> PackageOwner? {
        guard let parsedScope = try? Scope(scope), let parsedName = try? PackageName(name),
              let scopeRow = try await PackageScope.query(on: database)
            .filter(\.$name == parsedScope.value)
            .with(\.$organization)
            .first(),
              try await Package.query(on: database)
            .filter(\.$scope.$id == scopeRow.requireID())
            .filter(\.$name == parsedName.value)
            .first() != nil else { return nil }
        return PackageOwner(organizationID: scopeRow.$organization.id, organizationSlug: scopeRow.organization.slug)
    }

    private func visibleReleases(packageID: Package.IDValue) async throws -> [Release] {
        let rows = try await Release.query(on: database).filter(\.$package.$id == packageID).all()
        let ids = try rows.map { try $0.requireID() }
        guard !ids.isEmpty else { return rows }
        let quarantined = try await ReleaseQuarantine.query(on: database).filter(\.$id ~~ ids).all()
        let hidden = Set(quarantined.compactMap(\.id))
        return rows.filter { row in
            guard let id = row.id else { return false }
            return !hidden.contains(id)
        }
    }

    private func findRelease(packageID: Package.IDValue, version: SemanticVersion) async throws -> Release {
        guard let release = try await Release.query(on: database)
            .filter(\.$package.$id == packageID)
            .filter(\.$version == version.precedenceDescription)
            .first() else {
            throw RegistryReadError.versionNotFound
        }
        guard try await ReleaseQuarantine.find(release.requireID(), on: database) == nil else {
            throw RegistryReadError.versionNotFound
        }
        return release
    }
}
