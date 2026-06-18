import FluentKit

/// 데모 데이터 시드. **멱등**하게(유니크 키로 find-or-create) 데모 org/user/membership/scope/
/// package/release/artifact/repositoryMapping을 생성한다. 트랜잭션으로 묶어 원자적으로 적용한다.
///
/// 아티팩트 콘텐츠의 객체 스토리지(S3/MinIO) 업로드는 Phase 1 범위 밖이다 — 여기서는 무결성
/// 메타데이터(체크섬·크기·스토리지 키)만 채운다.
public enum DemoSeed {
    /// 빈 콘텐츠의 SHA-256(데모 아티팩트 placeholder — 실제 업로드 없음).
    static let placeholderChecksum = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    public static func run(on database: any Database) async throws {
        try await database.transaction { db in
            let organization = try await findOrCreateOrganization(slug: "demo", name: "Demo Organization", on: db)
            let organizationID = try organization.requireID()

            let user = try await findOrCreateUser(email: "demo@swiftregistry.io", name: "Demo User", on: db)
            try await ensureMembership(userID: try user.requireID(), organizationID: organizationID, role: .owner, on: db)

            let scope = try await findOrCreateScope(try Scope("demo"), organizationID: organizationID, on: db)
            let package = try await findOrCreatePackage(try PackageName("example"), scopeID: try scope.requireID(), on: db)
            let packageID = try package.requireID()

            let release = try await findOrCreateRelease(try SemanticVersion("1.0.0"), packageID: packageID, on: db)
            try await ensureArtifact(releaseID: try release.requireID(), on: db)
            try await ensureRepositoryMapping(packageID: packageID,
                                              url: try RepositoryURL("https://github.com/demo/example"), on: db)
        }
    }

    private static func findOrCreateOrganization(slug: String, name: String, on db: any Database) async throws -> Organization {
        if let existing = try await Organization.query(on: db).filter(\.$slug == slug).first() {
            return existing
        }
        let organization = try Organization(name: name, slug: slug)
        try await organization.create(on: db)
        return organization
    }

    private static func findOrCreateUser(email: String, name: String, on db: any Database) async throws -> User {
        let normalized = email.lowercased()
        if let existing = try await User.query(on: db).filter(\.$email == normalized).first() {
            return existing
        }
        let user = User(email: email, name: name)
        try await user.create(on: db)
        return user
    }

    private static func ensureMembership(
        userID: User.IDValue, organizationID: Organization.IDValue, role: MembershipRole, on db: any Database
    ) async throws {
        let existing = try await Membership.query(on: db)
            .filter(\.$user.$id == userID)
            .filter(\.$organization.$id == organizationID)
            .first()
        if existing != nil { return }
        try await Membership(userID: userID, organizationID: organizationID, role: role).create(on: db)
    }

    private static func findOrCreateScope(_ scope: Scope, organizationID: Organization.IDValue, on db: any Database) async throws -> PackageScope {
        if let existing = try await PackageScope.query(on: db).filter(\.$name == scope.value).first() {
            return existing
        }
        let model = PackageScope(organizationID: organizationID, scope: scope)
        try await model.create(on: db)
        return model
    }

    private static func findOrCreatePackage(_ name: PackageName, scopeID: PackageScope.IDValue, on db: any Database) async throws -> Package {
        if let existing = try await Package.query(on: db)
            .filter(\.$scope.$id == scopeID)
            .filter(\.$name == name.value)
            .first() {
            return existing
        }
        let model = Package(scopeID: scopeID, name: name)
        try await model.create(on: db)
        return model
    }

    private static func findOrCreateRelease(_ version: SemanticVersion, packageID: Package.IDValue, on db: any Database) async throws -> Release {
        if let existing = try await Release.query(on: db)
            .filter(\.$package.$id == packageID)
            .filter(\.$version == version.precedenceDescription)
            .first() {
            return existing
        }
        let model = Release(packageID: packageID, version: version)
        try await model.create(on: db)
        return model
    }

    private static func ensureArtifact(releaseID: Release.IDValue, on db: any Database) async throws {
        let existing = try await Artifact.query(on: db)
            .filter(\.$release.$id == releaseID)
            .filter(\.$kind == ArtifactKind.sourceArchive)
            .first()
        if existing != nil { return }
        let artifact = try Artifact(
            releaseID: releaseID,
            kind: .sourceArchive,
            checksum: placeholderChecksum,
            byteSize: 0,
            storageKey: "demo/demo.example/1.0.0/source-archive.zip"
        )
        try await artifact.create(on: db)
    }

    private static func ensureRepositoryMapping(packageID: Package.IDValue, url: RepositoryURL, on db: any Database) async throws {
        let existing = try await RepositoryMapping.query(on: db).filter(\.$package.$id == packageID).first()
        if existing != nil { return }
        try await RepositoryMapping(packageID: packageID, repositoryURL: url).create(on: db)
    }
}
